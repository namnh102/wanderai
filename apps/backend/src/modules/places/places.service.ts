import { Injectable, NotFoundException } from '@nestjs/common';
import { PrismaService } from '../../prisma/prisma.service';
import { Prisma } from '@prisma/client';
import * as fs from 'fs';
import * as path from 'path';
import { AiProxyService } from '../ai-proxy/ai-proxy.service';

import { osmAddress, osmAddressSql, osmOpeningHours, osmPhone, osmTag, osmWebsite } from './osm-tags';
import {
  buildPlaceOperationalProvenance,
  CURATED_LO1_POI_PROVENANCE,
} from './lo1-poi-provenance';
import { sanitizeDestination } from '../destinations/destination-trust';

// Re-exported for backwards compatibility; canonical implementation lives in osm-tags.ts.
export { osmAddress };

export function foldVietnameseSearch(text: string): string {
  return text
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[đĐ]/g, 'd')
    .toLowerCase()
    .replace(/\s+/g, ' ')
    .trim();
}

export interface PilotEnrichmentMeta {
  descriptionSourceUrl: string | null;
  descriptionLicense: string | null;
  imageAttributions: Array<{
    url: string;
    fullUrl?: string;
    commonsPageUrl?: string;
    license?: string;
    artist?: string | null;
    title?: string;
  }>;
  enrichmentTier?: string;
}

interface Lo1VerifiedMediaEntry {
  images: string[];
  coverImage: string | null;
  imageAttributions: PilotEnrichmentMeta['imageAttributions'];
}

@Injectable()
export class PlacesService {
  private pilotMetaCache: Map<string, PilotEnrichmentMeta> | null = null;
  private lo1MediaCache: Map<string, Lo1VerifiedMediaEntry> | null = null;

  constructor(
    private prisma: PrismaService,
    private aiProxyService: AiProxyService,
  ) {}

  private _getLo1MediaMap(): Map<string, Lo1VerifiedMediaEntry> {
    if (this.lo1MediaCache) return this.lo1MediaCache;
    const map = new Map<string, Lo1VerifiedMediaEntry>();
    const manifestFiles = [
      'lo1_16_poi_verified_manifest_v1.json',
      'batch2_40_poi_verified_media_manifest_v1.json',
    ];
    for (const fileName of manifestFiles) {
      const candidatePaths = [
        path.resolve(__dirname, `../../../../data/enrichment/${fileName}`),
        path.resolve(process.cwd(), `data/enrichment/${fileName}`),
        path.resolve(process.cwd(), `../../data/enrichment/${fileName}`),
      ];
      for (const p of candidatePaths) {
        if (!fs.existsSync(p)) continue;
        try {
          const parsed = JSON.parse(fs.readFileSync(p, 'utf-8'));
          for (const item of parsed?.items || []) {
            const placeId = typeof item?.place_id === 'string' ? item.place_id.trim() : '';
            if (!placeId) continue;
            const eligibleRaw = Array.isArray(item.eligible_images) ? item.eligible_images : [];
            const images: string[] = [];
            const imageAttributions: PilotEnrichmentMeta['imageAttributions'] = [];
            for (const im of eligibleRaw) {
              const url = typeof im?.image_url === 'string' ? im.image_url.trim() : '';
              if (!url.startsWith('https://')) continue;
              images.push(url);
              imageAttributions.push({
                url,
                ...(typeof im?.full_url === 'string' && im.full_url.trim()
                  ? { fullUrl: im.full_url.trim() }
                  : {}),
                ...(typeof im?.source_page_url === 'string' && im.source_page_url.trim()
                  ? { commonsPageUrl: im.source_page_url.trim() }
                  : {}),
                ...(typeof im?.license === 'string' && im.license.trim()
                  ? { license: im.license.trim() }
                  : {}),
                artist:
                  typeof im?.artist === 'string' && im.artist.trim() ? im.artist.trim() : null,
                ...(typeof im?.caption_exact === 'string' && im.caption_exact.trim()
                  ? { title: im.caption_exact.trim() }
                  : {}),
              });
            }
            map.set(placeId, {
              images,
              coverImage: images[0] ?? null,
              imageAttributions,
            });
          }
          break;
        } catch {
          // Non-fatal: optional manifest in stripped containers
        }
      }
    }
    this.lo1MediaCache = map;
    return map;
  }

  private _getPilotMetaMap(): Map<string, PilotEnrichmentMeta> {
    if (this.pilotMetaCache) return this.pilotMetaCache;
    const map = new Map<string, PilotEnrichmentMeta>();
    const candidatePaths = [
      path.resolve(__dirname, '../../../../data/enrichment/poi_enrichment_pilot_60_v1.json'),
      path.resolve(process.cwd(), 'data/enrichment/poi_enrichment_pilot_60_v1.json'),
      path.resolve(process.cwd(), '../../data/enrichment/poi_enrichment_pilot_60_v1.json'),
    ];
    for (const p of candidatePaths) {
      if (!fs.existsSync(p)) continue;
      try {
        const parsed = JSON.parse(fs.readFileSync(p, 'utf-8'));
        for (const item of parsed?.items || []) {
          if (item?.place_id) {
            map.set(item.place_id, {
              descriptionSourceUrl: item.description_source_url ?? null,
              descriptionLicense: item.description_license ?? null,
              imageAttributions: Array.isArray(item.image_attributions)
                ? item.image_attributions
                : [],
              enrichmentTier: item.enrichment_tier ?? undefined,
            });
          }
        }
        break;
      } catch {
        // Non-fatal: metadata enrichment manifest is optional on stripped containers
      }
    }

    // Authoritative Lô 1 (16 Hạ Long / Đà Nẵng POIs) media manifest overlay
    for (const [placeId, lo1Entry] of this._getLo1MediaMap().entries()) {
      const prev = map.get(placeId);
      map.set(placeId, {
        descriptionSourceUrl: prev?.descriptionSourceUrl ?? null,
        descriptionLicense: prev?.descriptionLicense ?? null,
        imageAttributions: lo1Entry.imageAttributions,
        enrichmentTier:
          lo1Entry.images.length > 0
            ? prev?.descriptionSourceUrl
              ? 'media_and_article'
              : 'media_or_article'
            : prev?.descriptionSourceUrl
              ? 'media_or_article'
              : 'osm_factual_only',
      });
    }

    this.pilotMetaCache = map;
    return map;
  }

  // Lấy danh sách địa điểm có pagination, search, category, destination, verifiedOnly
  async findAll(
    page: number = 1,
    limit: number = 20,
    search?: string,
    category?: string,
    destinationId?: string,
    verifiedOnly?: boolean,
  ) {
    const skip = (page - 1) * limit;
    const foldedSearch = search ? foldVietnameseSearch(search) : '';

    const baseWhere: Prisma.PlaceWhereInput = {
      deletedAt: null,
      ...(destinationId && { destinationId }),
      ...(verifiedOnly && {
        placeSources: { some: {} },
      }),
      ...(category && {
        category: {
          name: { equals: category.toLowerCase(), mode: 'insensitive' as Prisma.QueryMode },
        },
      }),
    };

    // `id` is the final unique tiebreaker: rating/reviewCount tie for nearly every verified POI, and
    // without a unique last key OFFSET pagination yields duplicate and missing rows across pages.
    const orderBy: Prisma.PlaceOrderByWithRelationInput[] = [
      { rating: { sort: 'desc', nulls: 'last' } },
      { reviewCount: 'desc' },
      { id: 'asc' },
    ];

    const include = {
      destination: {
        select: { id: true, name: true, slug: true, province: true },
      },
      category: {
        select: { id: true, name: true, icon: true, color: true },
      },
      placeSources: {
        select: {
          sourceName: true,
          sourceId: true,
          confidenceScore: true,
          rawData: true, // only used to derive the factual address; stripped below
        },
      },
      _count: {
        // Only trusted, non-deleted reviews are counted.
        select: { reviews: { where: { trusted: true, deletedAt: null } } },
      },
    } satisfies Prisma.PlaceInclude;

    const [rawItems, totalWithoutSearch] = foldedSearch
      ? [
          await this.prisma.place.findMany({
            where: baseWhere,
            orderBy,
            include,
          }),
          null,
        ]
      : await Promise.all([
          this.prisma.place.findMany({
            where: baseWhere,
            skip,
            take: limit,
            orderBy,
            include,
          }),
          this.prisma.place.count({ where: baseWhere }),
        ]);

    const mapped = rawItems.map((p) => {
      const osm = p.placeSources.find((s) => s.sourceName === 'osm');
      const raw = (osm?.rawData ?? null) as Record<string, unknown> | null;
      // Legacy seed prices are not backed by any authoritative dataset: never exposed publicly.
      const { priceMin: _priceMin, priceMax: _priceMax, ...publicPlace } = p;
      const trustedReviews = p._count.reviews;
      const resolvedPhone = osmPhone(raw);
      const operationalProvenance = buildPlaceOperationalProvenance({
        placeId: p.id,
        trustedReviewCount: trustedReviews,
        hasPhone: Boolean(resolvedPhone),
      });
      const derivedAddress =
        osmAddress(raw) ??
        operationalProvenance?.address ??
        CURATED_LO1_POI_PROVENANCE[p.id]?.address ??
        null;
      const lo1Media = this._getLo1MediaMap().get(p.id);
      const enrichmentMeta = this._getPilotMetaMap().get(p.id) ?? null;
      return {
        rawAddress: p.address,
        item: {
          ...publicPlace,
          ...(lo1Media
            ? { images: lo1Media.images, coverImage: lo1Media.coverImage }
            : {}),
          reviewCount: trustedReviews,
          rating: trustedReviews > 0 ? p.rating : null,
          placeSources: p.placeSources.map(({ rawData: _raw, ...s }) => s),
          // Factual OSM/official address only; never the importer-generated places.address.
          address: derivedAddress,
          openingHours:
            operationalProvenance?.openingHoursStatus === 'partial_conflict' &&
            operationalProvenance.openingHoursSummary
              ? operationalProvenance.openingHoursSummary
              : osmOpeningHours(raw) ??
                p.openingHours ??
                (operationalProvenance?.openingHoursStatus === 'verified'
                  ? operationalProvenance.openingHoursSummary
                  : null),
          enrichmentMeta,
          operationalProvenance,
          isVerified: p.placeSources.length > 0,
          provenanceCount: p.placeSources.length,
        },
      };
    });

    if (foldedSearch) {
      const matched = mapped
        .filter(({ item, rawAddress }) =>
          [item.name, item.nameEn, item.address, rawAddress].some(
            (candidate) =>
              typeof candidate === 'string' &&
              foldVietnameseSearch(candidate).includes(foldedSearch),
          ),
        )
        .map(({ item }) => item);

      const total = matched.length;
      return {
        items: matched.slice(skip, skip + limit),
        total,
        page,
        limit,
        totalPages: Math.ceil(total / limit),
      };
    }

    const items = mapped.map(({ item }) => item);
    const total = totalWithoutSearch ?? items.length;

    return {
      items,
      total,
      page,
      limit,
      totalPages: Math.ceil(total / limit),
    };
  }

  // Lấy chi tiết địa điểm: chỉ dữ kiện có thật trong DB / OSM tags, provenance, và đánh giá tin cậy.
  // Mọi trường không có dữ liệu trả về null (không bịa).
  async findById(id: string) {
    const place = await this.prisma.place.findUnique({
      where: { id },
      include: {
        destination: true,
        category: true,
        placeSources: {
          select: {
            id: true,
            sourceName: true,
            sourceId: true,
            rawName: true,
            confidenceScore: true,
            createdAt: true,
            rawData: true,
          },
        },
        reviews: {
          // Synthetic/untrusted reviews are never exposed as traveler reviews.
          where: { deletedAt: null, trusted: true },
          orderBy: { createdAt: 'desc' },
          include: {
            aspects: true,
            user: {
              select: {
                id: true,
                profile: {
                  select: { displayName: true, avatar: true },
                },
              },
            },
          },
        },
      },
    });

    // Trust boundary (W3-04 / PDG-004): a place without any provenance source is a legacy seed record, not a
    // verified tourism POI. It is not publicly servable. (No itinerary item or mobile path references them.)
    if (!place || place.deletedAt || place.placeSources.length === 0) {
      throw new NotFoundException({
        message: `Place with ID "${id}" not found`,
        errorCode: 'PLACE_NOT_FOUND',
      });
    }

    const osm = place.placeSources.find((s) => s.sourceName === 'osm');
    const raw = (osm?.rawData ?? null) as Record<string, unknown> | null;

    const sources = place.placeSources.map(({ rawData: sRaw, ...s }) => {
      const meta = (sRaw && typeof sRaw === 'object' ? (sRaw as Record<string, unknown>) : null);
      return {
        ...s,
        canonicalUrl:
          s.sourceName === 'osm'
            ? `https://www.openstreetmap.org/${s.sourceId}`
            : typeof meta?.['url'] === 'string'
              ? meta['url']
              : null,
        license:
          s.sourceName === 'osm'
            ? 'ODbL 1.0'
            : typeof meta?.['license'] === 'string'
              ? meta['license']
              : null,
        attribution:
          s.sourceName === 'osm'
            ? '© OpenStreetMap contributors'
            : typeof meta?.['attribution'] === 'string'
              ? meta['attribution']
              : null,
      };
    });

    const trustedReviewCount = place.reviews.length;
    const lo1Media = this._getLo1MediaMap().get(place.id) ?? null;
    const enrichmentMeta = this._getPilotMetaMap().get(place.id) ?? null;
    const resolvedPhone = osmPhone(raw);
    const operationalProvenance = buildPlaceOperationalProvenance({
      placeId: place.id,
      trustedReviewCount,
      hasPhone: Boolean(resolvedPhone),
    });

    // Legacy seed prices are not backed by any authoritative dataset: never exposed publicly.
    const { priceMin: _priceMin, priceMax: _priceMax, ...publicPlace } = place;

    return {
      ...publicPlace,
      ...(lo1Media
        ? { images: lo1Media.images, coverImage: lo1Media.coverImage }
        : {}),
      reviewCount: trustedReviewCount,
      rating: trustedReviewCount > 0 ? place.rating : null,
      destination: sanitizeDestination(place.destination),
      placeSources: sources,
      isVerified: true,
      provenanceCount: place.placeSources.length,
      // Dữ kiện dẫn xuất từ OSM tags (ưu tiên OSM tags, fallback sang hồ sơ nguồn chính thức đã xác minh; null = không có dữ liệu). Không dùng places.address (importer-generated).
      address: osmAddress(raw) ?? operationalProvenance?.address ?? null,
      description: place.description,
      openingHours:
        operationalProvenance?.openingHoursStatus === 'partial_conflict' &&
        operationalProvenance.openingHoursSummary
          ? operationalProvenance.openingHoursSummary
          : osmOpeningHours(raw) ??
            place.openingHours ??
            (operationalProvenance?.openingHoursStatus === 'verified'
              ? operationalProvenance.openingHoursSummary
              : null),
      website: osmWebsite(raw) ?? operationalProvenance?.website ?? null,
      phone: resolvedPhone,
      enrichmentMeta,
      operationalProvenance,
      source: osm
        ? {
            name: 'OpenStreetMap',
            sourceId: osm.sourceId,
            canonicalUrl: `https://www.openstreetmap.org/${osm.sourceId}`,
            license: 'ODbL 1.0',
            attribution: '© OpenStreetMap contributors',
          }
        : null,
    };
  }

  // Địa điểm nổi bật dựa trên hoạt động thật & độ đầy đủ nguồn/media (không metric giả)
  async findTrending(limit: number = 10, destinationId?: string, category?: string) {
    const safeLimit = Math.min(Math.max(1, limit), 50);

    const rows = await this.prisma.place.findMany({
      where: {
        deletedAt: null,
        placeSources: { some: {} },
        ...(destinationId && { destinationId }),
        ...(category && {
          category: {
            name: { equals: category.toLowerCase(), mode: 'insensitive' as Prisma.QueryMode },
          },
        }),
      },
      include: {
        destination: {
          select: { id: true, name: true, slug: true, province: true },
        },
        category: {
          select: { id: true, name: true, icon: true, color: true },
        },
        placeSources: {
          select: {
            sourceName: true,
            sourceId: true,
            confidenceScore: true,
            createdAt: true,
            rawData: true,
          },
        },
        _count: {
          select: {
            reviews: { where: { trusted: true, deletedAt: null } },
            itineraryItems: true,
          },
        },
      },
      orderBy: [{ reviewCount: 'desc' }, { updatedAt: 'desc' }, { id: 'asc' }],
      take: 250,
    });

    const ranked = rows
      .map((p) => {
        const osm = p.placeSources.find((s) => s.sourceName === 'osm');
        const raw = (osm?.rawData ?? null) as Record<string, unknown> | null;
        const osmTimestamp = osmTag(raw, 'osm_timestamp', '_osm_base_timestamp', 'osm_base');
        const trustedReviews = p._count.reviews;
        const itineraryMentions = p._count.itineraryItems;
        const lo1Media = this._getLo1MediaMap().get(p.id) ?? null;
        const enrichmentMeta = this._getPilotMetaMap().get(p.id) ?? null;
        const resolvedPhone = osmPhone(raw);
        const operationalProvenance = buildPlaceOperationalProvenance({
          placeId: p.id,
          trustedReviewCount: trustedReviews,
          hasPhone: Boolean(resolvedPhone),
        });
        const effectiveCoverImage =
          lo1Media?.coverImage ??
          (typeof p.coverImage === 'string' && p.coverImage.trim().length > 0
            ? p.coverImage.trim()
            : null);
        const hasCoverImage = Boolean(effectiveCoverImage);
        const hasDescription = typeof p.description === 'string' && p.description.trim().length > 0;
        const multiSourceBonus = p.placeSources.length > 1 ? 10 : 0;

        // Pure factual composite score from real activity + curated media/prose completeness.
        const activityScore =
          trustedReviews * 25 +
          itineraryMentions * 15 +
          (hasCoverImage ? 20 : 0) +
          (hasDescription ? 12 : 0) +
          multiSourceBonus;

        const { priceMin: _pm, priceMax: _px, _count, placeSources, ...pub } = p;
        return {
          ...pub,
          ...(lo1Media
            ? { images: lo1Media.images, coverImage: lo1Media.coverImage }
            : {}),
          rating: trustedReviews > 0 ? p.rating : null,
          reviewCount: trustedReviews,
          destination: p.destination,
          category: p.category,
          placeSources: placeSources.map(({ rawData: _raw, ...s }) => s),
          address: osmAddress(raw) ?? operationalProvenance?.address ?? null,
          openingHours:
            operationalProvenance?.openingHoursStatus === 'partial_conflict' &&
            operationalProvenance.openingHoursSummary
              ? operationalProvenance.openingHoursSummary
              : osmOpeningHours(raw) ??
                p.openingHours ??
                (operationalProvenance?.openingHoursStatus === 'verified'
                  ? operationalProvenance.openingHoursSummary
                  : null),
          website: osmWebsite(raw) ?? operationalProvenance?.website ?? null,
          phone: resolvedPhone,
          enrichmentMeta,
          operationalProvenance,
          isVerified: true,
          provenanceCount: placeSources.length,
          freshness: {
            trustedReviewCount: trustedReviews,
            itineraryMentions,
            hasCoverImage,
            hasDescription,
            osmTimestamp,
            activityScore,
            rankingBasis: 'verified_activity_and_enrichment_completeness',
          },
        };
      })
      .sort(
        (a, b) =>
          b.freshness.activityScore - a.freshness.activityScore ||
          b.freshness.trustedReviewCount - a.freshness.trustedReviewCount ||
          a.id.localeCompare(b.id),
      )
      .slice(0, safeLimit);

    return {
      items: ranked,
      total: ranked.length,
      limit: safeLimit,
      rankingBasis: 'verified_activity_and_enrichment_completeness',
    };
  }

  // Tìm kiếm địa điểm lân cận bằng PostGIS ST_DWithin
  async findNearby(
    lat: number,
    lng: number,
    radiusKm: number = 10,
    limit: number = 20,
    verifiedOnly: boolean = false,
  ) {
    const places = await this.prisma.$queryRaw<any[]>`
      SELECT 
        p.id, 
        p.name, 
        p.name_en AS "nameEn", 
        p.description,
        p.cover_image AS "coverImage",
        p.opening_hours AS "openingHours",
        (
          SELECT ${osmAddressSql('ps.raw_data')}
          FROM place_sources ps
          WHERE ps.place_id = p.id AND ps.source_name = 'osm'
          ORDER BY ps.created_at ASC
          LIMIT 1
        ) AS address,
        p.latitude, 
        p.longitude, 
        p.rating, 
        (
          SELECT COUNT(*)::int
          FROM reviews r
          WHERE r.place_id = p.id AND r.trusted = true AND r.deleted_at IS NULL
        ) AS "trustedReviewCount",
        c.name AS "categoryName",
        d.name AS "destinationName",
        (EXISTS (SELECT 1 FROM place_sources ps WHERE ps.place_id = p.id)) AS "isVerified",
        ST_Distance(
          ST_SetSRID(ST_MakePoint(p.longitude, p.latitude), 4326)::geography,
          ST_SetSRID(ST_MakePoint(${lng}, ${lat}), 4326)::geography
        ) / 1000 AS "distanceKm"
      FROM places p
      LEFT JOIN place_categories c ON p.category_id = c.id
      LEFT JOIN destinations d ON p.destination_id = d.id
      WHERE p.deleted_at IS NULL
        AND p.latitude IS NOT NULL
        ${verifiedOnly ? Prisma.sql`AND EXISTS (SELECT 1 FROM place_sources ps WHERE ps.place_id = p.id)` : Prisma.empty}
        AND ST_DWithin(
          ST_SetSRID(ST_MakePoint(p.longitude, p.latitude), 4326)::geography,
          ST_SetSRID(ST_MakePoint(${lng}, ${lat}), 4326)::geography,
          ${radiusKm * 1000}
        )
      ORDER BY "distanceKm" ASC, p.id ASC
      LIMIT ${limit};
    `;

    return places.map((row) => {
      const trustedReviews = Number(row.trustedReviewCount ?? 0);
      const lo1Media = this._getLo1MediaMap().get(row.id) ?? null;
      const enrichmentMeta = this._getPilotMetaMap().get(row.id) ?? null;
      const operationalProvenance = buildPlaceOperationalProvenance({
        placeId: row.id,
        trustedReviewCount: trustedReviews,
        hasPhone: false,
      });
      const { trustedReviewCount: _trc, ...rest } = row;
      return {
        ...rest,
        ...(lo1Media
          ? { images: lo1Media.images, coverImage: lo1Media.coverImage }
          : {}),
        reviewCount: trustedReviews,
        rating: trustedReviews > 0 ? row.rating : null,
        address:
          rest.address ??
          operationalProvenance?.address ??
          CURATED_LO1_POI_PROVENANCE[row.id]?.address ??
          null,
        openingHours:
          operationalProvenance?.openingHoursStatus === 'partial_conflict' &&
          operationalProvenance.openingHoursSummary
            ? operationalProvenance.openingHoursSummary
            : rest.openingHours ??
              (operationalProvenance?.openingHoursStatus === 'verified'
                ? operationalProvenance.openingHoursSummary
                : null),
        enrichmentMeta,
        operationalProvenance,
      };
    });
  }

  // Gợi ý địa điểm cá nhân hóa dựa trên TravelPreference (REC-A)
  async getRecommendations(
    userId: string,
    destination?: string,
    topK: number = 10,
    model: string = 'rec-a1',
  ) {
    const pref = await this.prisma.travelPreference.findUnique({
      where: { userId },
    });

    const userPrefs = pref
      ? {
          interests: pref.interests,
          travelStyle: pref.travelStyle,
          budgetMin: pref.budgetMin,
          budgetMax: pref.budgetMax,
          preferredGroup: pref.preferredGroup,
          avoidances: pref.avoidances,
          dietaryNeeds: pref.dietaryNeeds,
        }
      : { interests: [] };

    return this.aiProxyService.getPlaceRecommendations(userPrefs, destination, topK, model);
  }
}
