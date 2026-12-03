import {
  Injectable,
  Logger,
  NotFoundException,
  ForbiddenException,
  BadRequestException,
  UnprocessableEntityException,
} from '@nestjs/common';
import { randomUUID } from 'crypto';
import { performance } from 'perf_hooks';
import { PrismaService } from '../../prisma/prisma.service';
import { TripStatus } from '@prisma/client';
import { CreateTripDto } from './dto/create-trip.dto';
import { UpdateTripDto } from './dto/update-trip.dto';
import { AddItineraryDto } from './dto/add-itinerary.dto';
import { BulkItineraryDto } from './dto/bulk-itinerary.dto';
import { ReorderItineraryDto } from './dto/reorder-itinerary.dto';
import { PlanTripDto } from './dto/plan-trip.dto';
import { AiProxyService } from '../ai-proxy/ai-proxy.service';
import {
  evaluateItineraryDays,
  parseStrictHhmm,
  resolveEffectiveDayDateIso,
  VerifiedPlaceConstraintInfo,
} from './itinerary-constraints.util';
import {
  attachVerifiedProvenanceNote,
  classifyItineraryDayItemsCostProvenance,
  CostProvenanceBreakdown,
  formatCostProvenanceSummaryVi,
  parseTravelerAudienceContext,
  PlaceProvenanceSourceRow,
  stripVerifiedProvenanceMarkers,
} from './c4-cost-provenance.util';

const UUID_LIKE_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Unicode-safe Vietnamese budget parser (WANDY-BE-02 fix).
 * Uses Unicode lookarounds `(?![\p{L}\p{N}_])` instead of ASCII `\b` so
 * `"1 trẻ em"`, `"1 tre em"`, `"bé cao 1m2"`, `"1 trung tâm"` NEVER match `"1 tr"`.
 */
export function extractPromptBudgetVnd(rawPrompt?: string | null): number | undefined {
  if (typeof rawPrompt !== 'string' || rawPrompt.trim().length === 0) {
    return undefined;
  }
  const lower = rawPrompt.trim().toLowerCase();

  // 1a. Shorthand "1tr5", "2 triệu 5" -> 1.500.000đ, 2.500.000đ
  const mTrieuCompound = lower.match(
    /(?<![\p{L}\p{N}_.,/])(\d{1,4})\s*(?:triệu|trieu|tr)\s*(\d{1,2})(?![\p{L}\p{N}_])/iu,
  );
  if (mTrieuCompound) {
    const whole = Number(mTrieuCompound[1]);
    const fracStr = mTrieuCompound[2];
    const frac = Number(fracStr) / Math.pow(10, fracStr.length);
    const val = Math.round((whole + frac) * 1_000_000);
    if (Number.isFinite(val) && val > 0) return val;
  }

  // 1b. Standard "1 tr", "1 triệu", "1,5 triệu", "1.5 tr"
  const mTrieu = lower.match(
    /(?<![\p{L}\p{N}_.,/])(\d{1,4}(?:[.,]\d{1,2})?)\s*(?:triệu|trieu|tr)(?![\p{L}\p{N}_])/iu,
  );
  if (mTrieu) {
    const parsed = Number(mTrieu[1].replace(',', '.'));
    const val = Math.round(parsed * 1_000_000);
    if (Number.isFinite(val) && val > 0) return val;
  }

  // 2. Explicit VND ("3.000.000đ", "1.000.000 đồng", "500000 vnđ"), excluding per-person/per-entry unit prices
  const mVnd = lower.match(
    /(?<![\p{L}\p{N}_.,/])(\d{1,3}(?:[.,]\d{3})+|\d{5,9})\s*(?:đồng|dong|vnd|vnđ|đ)(?![\p{L}\p{N}_])(?![\s/]*(?:lượt|luot|người|nguoi|vé|ve|khách|khach))/iu,
  );
  if (mVnd) {
    const digits = mVnd[1].replace(/[^\d]/g, '');
    if (digits) {
      const val = Number(digits);
      if (Number.isFinite(val) && val > 0) return val;
    }
  }

  // 3. Thousands shorthand ("500k", "800 nghìn")
  const mK = lower.match(
    /(?<![\p{L}\p{N}_.,/])(\d{2,5})\s*(?:nghìn|nghin|ngàn|ngan|k)(?![\p{L}\p{N}_])(?![\s/]*(?:lượt|luot|người|nguoi|vé|ve|khách|khach))/iu,
  );
  if (mK) {
    const val = Number(mK[1]) * 1000;
    if (Number.isFinite(val) && val > 0) return val;
  }

  return undefined;
}

export function normalizeVietnamesePlaceKey(raw?: string | null): string {
  if (typeof raw !== 'string') return '';
  return raw
    .trim()
    .toLowerCase()
    .replace(/đ/g, 'd')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[^a-z0-9]+/g, ' ')
    .trim()
    .replace(/\s+/g, ' ');
}

function normalizeHhmmOrUndefined(raw?: string | null): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const m = raw.trim().match(/^(\d{1,2}):(\d{2})$/);
  if (!m) return raw.trim() || undefined;
  const hh = Number(m[1]);
  const mm = Number(m[2]);
  if (hh < 0 || hh > 23 || mm < 0 || mm > 59) return raw.trim();
  return `${String(hh).padStart(2, '0')}:${String(mm).padStart(2, '0')}`;
}

@Injectable()
export class TripsService {
  private readonly logger = new Logger(TripsService.name);

  constructor(
    private prisma: PrismaService,
    private aiProxyService: AiProxyService,
  ) {}

  // POST /trips
  async create(userId: string, data: CreateTripDto) {
    if (data.startDate && data.endDate) {
      const start = new Date(data.startDate);
      const end = new Date(data.endDate);
      if (end < start) {
        throw new BadRequestException('Ngày kết thúc phải sau ngày bắt đầu');
      }
    }

    if (data.totalBudget !== undefined && data.totalBudget < 0) {
      throw new BadRequestException('Ngân sách không được nhỏ hơn 0');
    }

    if (data.destinationId) {
      const dest = await this.prisma.destination.findUnique({
        where: { id: data.destinationId },
      });
      if (!dest || dest.deletedAt) {
        throw new NotFoundException('Điểm đến không tồn tại');
      }
    }

    return this.prisma.trip.create({
      data: {
        userId,
        title: data.title.trim(),
        description: data.description?.trim(),
        destinationId: data.destinationId,
        startDate: data.startDate ? new Date(data.startDate) : null,
        endDate: data.endDate ? new Date(data.endDate) : null,
        totalBudget: data.totalBudget,
        currency: data.currency ?? 'VND',
        travelStyle: data.travelStyle,
        interests: data.interests ?? [],
        status: TripStatus.DRAFT,
        members: {
          create: {
            userId,
            role: 'owner',
          },
        },
      },
      include: {
        destination: {
          select: { id: true, name: true, coverImage: true, province: true },
        },
        members: {
          include: {
            user: {
              select: {
                id: true,
                email: true,
                profile: { select: { displayName: true, avatar: true } },
              },
            },
          },
        },
      },
    });
  }

  // GET /trips
  async findAll(userId: string) {
    return this.prisma.trip.findMany({
      where: {
        deletedAt: null,
        OR: [
          { userId },
          { members: { some: { userId } } },
        ],
      },
      orderBy: { createdAt: 'desc' },
      include: {
        destination: {
          select: { id: true, name: true, coverImage: true, province: true },
        },
        _count: { select: { members: true, itineraries: true } },
      },
    });
  }

  // GET /trips/:id
  async findById(id: string, userId: string) {
    const trip = await this.prisma.trip.findFirst({
      where: { id, deletedAt: null },
      include: {
        destination: {
          select: {
            id: true,
            name: true,
            nameEn: true,
            coverImage: true,
            province: true,
            region: true,
          },
        },
        itineraries: {
          orderBy: { dayNumber: 'asc' },
          include: {
            items: {
              orderBy: { orderIndex: 'asc' },
              include: {
                place: {
                  select: {
                    id: true,
                    name: true,
                    address: true,
                    coverImage: true,
                    latitude: true,
                    longitude: true,
                  },
                },
              },
            },
          },
        },
        members: {
          include: {
            user: {
              select: {
                id: true,
                email: true,
                profile: { select: { displayName: true, avatar: true } },
              },
            },
          },
        },
      },
    });

    if (!trip) {
      throw new NotFoundException('Chuyến đi không tồn tại');
    }

    const isMember = trip.members.some((m) => m.userId === userId);
    if (trip.userId !== userId && !isMember) {
      throw new ForbiddenException('Bạn không có quyền xem chuyến đi này');
    }

    const itinerariesList = Array.isArray(trip.itineraries)
      ? trip.itineraries
      : null;
    const totalSavedItems = itinerariesList
      ? itinerariesList.reduce(
          (acc, d) => acc + (Array.isArray(d.items) ? d.items.length : 0),
          0,
        )
      : 0;

    if (!itinerariesList || totalSavedItems === 0) {
      return trip;
    }

    const savedPlaceIds = Array.from(
      new Set(
        itinerariesList
          .flatMap((d) => d.items ?? [])
          .map((i) => i.placeId)
          .filter(
            (pid): pid is string =>
              typeof pid === 'string' && pid.trim().length > 0,
          ),
      ),
    );
    const sourcesByPlaceId = new Map<string, PlaceProvenanceSourceRow[]>();
    if (savedPlaceIds.length > 0) {
      const placeRows = await this.prisma.place.findMany({
        where: { id: { in: savedPlaceIds }, deletedAt: null },
        select: {
          id: true,
          placeSources: { select: { sourceName: true, rawData: true } },
        },
      });
      if (Array.isArray(placeRows)) {
        for (const p of placeRows) {
          sourcesByPlaceId.set(
            p.id,
            Array.isArray((p as any).placeSources)
              ? ((p as any).placeSources as PlaceProvenanceSourceRow[])
              : [],
          );
        }
      }
    }

    let verifiedPlaceCostTotal = 0;
    let verifiedPlaceCostItemCount = 0;
    let verifiedFreeItemCount = 0;
    let unverifiedAiEstimatedCostTotal = 0;
    let unverifiedAiEstimatedItemCount = 0;
    let unknownCostItemCount = 0;
    let knownCostTotal = 0;

    const enrichedItineraries = itinerariesList.map((day) => {
      const dayItems = day.items ?? [];
      const dayClassifications = classifyItineraryDayItemsCostProvenance({
        mode: 'SAVED',
        items: dayItems.map((item) => ({
          estimatedCost: item.estimatedCost,
          resolvedPlaceId: item.placeId,
          notes: item.notes,
          activity: item.activity,
          startTime: item.startTime,
          endTime: item.endTime,
          placeSources: item.placeId
            ? (sourcesByPlaceId.get(item.placeId) ?? [])
            : null,
        })),
      });
      const enrichedItems = dayItems.map((item, idx) => {
        const classified = dayClassifications[idx];
        if (classified.costStatus === 'UNKNOWN') {
          unknownCostItemCount += 1;
        } else {
          const numericCost = Math.max(0, Math.trunc(item.estimatedCost ?? 0));
          knownCostTotal += numericCost;
          if (classified.costStatus === 'VERIFIED') {
            verifiedPlaceCostTotal += numericCost;
            verifiedPlaceCostItemCount += 1;
            if (classified.isVerifiedFree) {
              verifiedFreeItemCount += 1;
            }
          } else {
            unverifiedAiEstimatedCostTotal += numericCost;
            unverifiedAiEstimatedItemCount += 1;
          }
        }
        const sanitizedNotes =
          classified.costStatus === 'VERIFIED'
            ? item.notes
            : typeof item.notes === 'string'
              ? stripVerifiedProvenanceMarkers(item.notes) || null
              : item.notes;
        return {
          ...item,
          notes: sanitizedNotes,
          costStatus: classified.costStatus,
          costBadgeVi: classified.costBadgeVi,
          isVerifiedFree: classified.isVerifiedFree,
          costSourceVerified: classified.costSourceVerified,
          verifiedSourceUrl: classified.verifiedSourceUrl,
        };
      });
      return {
        ...day,
        items: enrichedItems,
      };
    });

    const savedBreakdown: CostProvenanceBreakdown = {
      verifiedPlaceCostTotal,
      verifiedPlaceCostItemCount,
      verifiedFreeItemCount,
      unverifiedAiEstimatedCostTotal,
      unverifiedAiEstimatedItemCount,
      unknownCostItemCount,
    };
    const isOverBudget =
      typeof trip.totalBudget === 'number' &&
      trip.totalBudget > 0 &&
      knownCostTotal > trip.totalBudget;

    return {
      ...trip,
      itineraries: enrichedItineraries,
      costProvenanceBreakdown: savedBreakdown,
      costSummaryText: formatCostProvenanceSummaryVi(savedBreakdown, {
        totalBudget: trip.totalBudget,
        isOverBudget,
        knownCostTotal,
      }),
    };
  }

  // PUT /trips/:id
  async update(id: string, userId: string, data: UpdateTripDto) {
    const trip = await this.prisma.trip.findFirst({
      where: { id, deletedAt: null },
    });

    if (!trip) {
      throw new NotFoundException('Chuyến đi không tồn tại');
    }

    if (trip.userId !== userId) {
      throw new ForbiddenException('Bạn không có quyền chỉnh sửa chuyến đi này');
    }

    const newStart = data.startDate ? new Date(data.startDate) : trip.startDate;
    const newEnd = data.endDate ? new Date(data.endDate) : trip.endDate;
    if (newStart && newEnd && newEnd < newStart) {
      throw new BadRequestException('Ngày kết thúc phải sau ngày bắt đầu');
    }

    if (data.totalBudget !== undefined && data.totalBudget < 0) {
      throw new BadRequestException('Ngân sách không được nhỏ hơn 0');
    }

    if (data.destinationId) {
      const dest = await this.prisma.destination.findUnique({
        where: { id: data.destinationId },
      });
      if (!dest || dest.deletedAt) {
        throw new NotFoundException('Điểm đến không tồn tại');
      }
    }

    const updateData: any = {};
    if (data.title) updateData.title = data.title.trim();
    if (data.description !== undefined) updateData.description = data.description?.trim();
    if (data.startDate) updateData.startDate = new Date(data.startDate);
    if (data.endDate) updateData.endDate = new Date(data.endDate);
    if (data.totalBudget !== undefined) updateData.totalBudget = data.totalBudget;
    if (data.currency) updateData.currency = data.currency;
    if (data.travelStyle) updateData.travelStyle = data.travelStyle;
    if (data.interests) updateData.interests = data.interests;
    if (data.status) updateData.status = data.status;
    if (data.destinationId) updateData.destinationId = data.destinationId;

    return this.prisma.trip.update({
      where: { id },
      data: updateData,
      include: {
        destination: { select: { id: true, name: true, coverImage: true, province: true } },
      },
    });
  }

  // DELETE /trips/:id
  async delete(id: string, userId: string) {
    const trip = await this.prisma.trip.findFirst({
      where: { id, deletedAt: null },
    });

    if (!trip) {
      throw new NotFoundException('Chuyến đi không tồn tại');
    }

    if (trip.userId !== userId) {
      throw new ForbiddenException('Bạn không có quyền xóa chuyến đi này');
    }

    await this.prisma.trip.update({
      where: { id },
      data: { deletedAt: new Date() },
    });

    return { message: 'Đã xóa chuyến đi thành công' };
  }

  private async _assertVerifiedPlaces(
    placeIds: Array<string | undefined | null>,
  ): Promise<Map<string, VerifiedPlaceConstraintInfo>> {
    const uniqueIds = Array.from(
      new Set(
        placeIds
          .filter((id): id is string => typeof id === 'string' && id.trim().length > 0)
          .map((id) => id.trim()),
      ),
    );
    const byId = new Map<string, VerifiedPlaceConstraintInfo>();
    if (uniqueIds.length === 0) {
      return byId;
    }

    const found = await this.prisma.place.findMany({
      where: {
        id: { in: uniqueIds },
        deletedAt: null,
        placeSources: { some: {} },
      },
      select: { id: true, name: true, nameEn: true, openingHours: true },
    });
    for (const p of found) {
      byId.set(p.id, {
        id: p.id,
        name: p.name ?? p.id,
        nameEn: p.nameEn ?? null,
        openingHours: p.openingHours ?? null,
      });
    }
    const missingId = uniqueIds.find((id) => !byId.has(id));
    if (missingId) {
      throw new NotFoundException({
        message: `Place with ID "${missingId}" not found`,
        errorCode: 'PLACE_NOT_FOUND',
      });
    }
    return byId;
  }

  private async _resolveVerifiedPlacesForPreview(
    destinationId: string | null | undefined,
    rawDays: any[],
    destinationName?: string | null,
    verifiedContextPlace?: VerifiedPlaceConstraintInfo | null,
  ): Promise<{
    byId: Map<string, VerifiedPlaceConstraintInfo>;
    destPlacesList: VerifiedPlaceConstraintInfo[];
    placeSourcesById: Map<string, PlaceProvenanceSourceRow[]>;
  }> {
    const byId = new Map<string, VerifiedPlaceConstraintInfo>();
    const destPlacesList: VerifiedPlaceConstraintInfo[] = [];
    const placeSourcesById = new Map<string, PlaceProvenanceSourceRow[]>();

    if (verifiedContextPlace) {
      byId.set(verifiedContextPlace.id, verifiedContextPlace);
    }

    const explicitIds = new Set<string>();
    let hasItemsToResolve = false;
    for (const day of rawDays) {
      for (const item of day?.items ?? []) {
        const rawId = item?.place_id ?? item?.placeId;
        if (typeof rawId === 'string' && UUID_LIKE_RE.test(rawId.trim())) {
          explicitIds.add(rawId.trim());
        }
        const rawName = item?.place_name ?? item?.placeName;
        if (typeof rawName === 'string' && rawName.trim().length > 0) {
          hasItemsToResolve = true;
        }
      }
    }

    if (explicitIds.size > 0) {
      const explicitPlaces = await this.prisma.place.findMany({
        where: {
          id: { in: Array.from(explicitIds) },
          ...(destinationId ? { destinationId } : {}),
          deletedAt: null,
          placeSources: { some: {} },
        },
        select: {
          id: true,
          name: true,
          nameEn: true,
          openingHours: true,
          placeSources: { select: { sourceName: true, rawData: true } },
        },
      });
      for (const p of explicitPlaces ?? []) {
        byId.set(p.id, {
          id: p.id,
          name: p.name ?? p.id,
          nameEn: p.nameEn ?? null,
          openingHours: p.openingHours ?? null,
        });
        placeSourcesById.set(
          p.id,
          Array.isArray((p as any).placeSources)
            ? ((p as any).placeSources as PlaceProvenanceSourceRow[])
            : [],
        );
      }
    }

    if (destinationId && (hasItemsToResolve || verifiedContextPlace)) {
      const destPlaces = await this.prisma.place.findMany({
        where: {
          destinationId,
          deletedAt: null,
          placeSources: { some: {} },
        },
        select: {
          id: true,
          name: true,
          nameEn: true,
          openingHours: true,
          placeSources: { select: { sourceName: true, rawData: true } },
        },
      });

      for (const p of destPlaces ?? []) {
        const info: VerifiedPlaceConstraintInfo = {
          id: p.id,
          name: p.name ?? p.id,
          nameEn: p.nameEn ?? null,
          openingHours: p.openingHours ?? null,
        };
        byId.set(p.id, info);
        destPlacesList.push(info);
        placeSourcesById.set(
          p.id,
          Array.isArray((p as any).placeSources)
            ? ((p as any).placeSources as PlaceProvenanceSourceRow[])
            : [],
        );
      }
    }

    return { byId, destPlacesList, placeSourcesById };
  }

  private _resolveSinglePreviewItemPlaceId(params: {
    rawPlaceId?: unknown;
    rawPlaceName?: string;
    activity?: string;
    dayItemsCount: number;
    destinationName?: string | null;
    placesById: Map<string, VerifiedPlaceConstraintInfo>;
    destPlacesList: VerifiedPlaceConstraintInfo[];
    verifiedContextPlace?: VerifiedPlaceConstraintInfo | null;
  }): string | null {
    const {
      rawPlaceId,
      rawPlaceName,
      activity,
      dayItemsCount,
      destinationName,
      placesById,
      destPlacesList,
      verifiedContextPlace,
    } = params;

    // Priority 1: Explicit verified placeId on the item belonging to trip destination
    if (typeof rawPlaceId === 'string' && placesById.has(rawPlaceId.trim())) {
      return rawPlaceId.trim();
    }

    const itemNorm = normalizeVietnamesePlaceKey(rawPlaceName);
    const actNorm = normalizeVietnamesePlaceKey(activity);
    const destNorm = normalizeVietnamesePlaceKey(destinationName);
    const itemCore =
      destNorm && itemNorm.endsWith(` ${destNorm}`)
        ? itemNorm.slice(0, itemNorm.length - destNorm.length - 1).trim()
        : itemNorm;

    const getPlaceNormKeys = (p: VerifiedPlaceConstraintInfo): string[] => {
      const keys = [
        normalizeVietnamesePlaceKey(p.name),
        normalizeVietnamesePlaceKey(p.nameEn),
        destNorm && p.name
          ? normalizeVietnamesePlaceKey(`${p.name} ${destinationName}`)
          : '',
      ].filter((k) => k.length > 0);
      return Array.from(new Set(keys));
    };

    // Priority 2: Verified placeId in conversation/trip context when the item targets that POI
    if (verifiedContextPlace && placesById.has(verifiedContextPlace.id)) {
      const ctxNorm = normalizeVietnamesePlaceKey(verifiedContextPlace.name);
      const ctxNormEn = normalizeVietnamesePlaceKey(verifiedContextPlace.nameEn);
      const otherExact = itemNorm
        ? destPlacesList.filter(
            (p) =>
              p.id !== verifiedContextPlace.id &&
              getPlaceNormKeys(p).some(
                (k) =>
                  k === itemNorm ||
                  (itemCore.split(' ').length >= 2 && k === itemCore),
              ),
          )
        : [];

      if (otherExact.length === 0) {
        if ((!itemNorm || itemNorm === destNorm) && dayItemsCount === 1) {
          return verifiedContextPlace.id;
        }
        if (
          itemNorm &&
          (itemNorm === ctxNorm ||
            (ctxNormEn && itemNorm === ctxNormEn) ||
            (itemNorm.length >= 4 && ` ${ctxNorm} `.includes(` ${itemNorm} `)) ||
            (ctxNorm.length >= 4 && ` ${itemNorm} `.includes(` ${ctxNorm} `)) ||
            (ctxNormEn &&
              itemNorm.length >= 4 &&
              ` ${ctxNormEn} `.includes(` ${itemNorm} `)))
        ) {
          return verifiedContextPlace.id;
        }
        if (
          (!itemNorm || itemNorm === destNorm) &&
          actNorm &&
          ((ctxNorm.length >= 4 && ` ${actNorm} `.includes(` ${ctxNorm} `)) ||
            (ctxNormEn &&
              ctxNormEn.length >= 4 &&
              ` ${actNorm} `.includes(` ${ctxNormEn} `)))
        ) {
          return verifiedContextPlace.id;
        }
      }
    }

    // Priority 3: City-scoped normalized name match — attach ONLY when uniquely resolved (1 match)
    if (!itemNorm || destPlacesList.length === 0) {
      return null;
    }

    const exactMatches = destPlacesList.filter((p) =>
      getPlaceNormKeys(p).some(
        (k) =>
          k === itemNorm ||
          (itemCore.split(' ').length >= 2 && k === itemCore),
      ),
    );
    if (exactMatches.length === 1) {
      return exactMatches[0].id;
    }
    if (exactMatches.length >= 2) {
      return null;
    }

    if (itemNorm.split(' ').length >= 2 && itemNorm.length >= 6) {
      const partialMatches = destPlacesList.filter((p) => {
        const pNorm = normalizeVietnamesePlaceKey(p.name);
        const pNormEn = normalizeVietnamesePlaceKey(p.nameEn);
        return (
          (pNorm.length > 0 && ` ${pNorm} `.includes(` ${itemNorm} `)) ||
          (pNorm.split(' ').length >= 2 &&
            pNorm.length >= 6 &&
            ` ${itemNorm} `.includes(` ${pNorm} `)) ||
          (pNormEn.length > 0 && ` ${pNormEn} `.includes(` ${itemNorm} `))
        );
      });
      if (partialMatches.length === 1) {
        return partialMatches[0].id;
      }
    }

    return null;
  }

  // POST /trips/:id/itinerary — thêm hoạt động
  async addItineraryItem(
    tripId: string,
    userId: string,
    data: AddItineraryDto,
    idempotencyKey?: string,
  ) {
    await this.findById(tripId, userId); // Authorization check

    if (data.placeId) {
      await this._assertVerifiedPlaces([data.placeId]);
    }

    const rawRequestId = data.clientRequestId?.trim() || idempotencyKey?.trim();
    const effectiveClientRequestId =
      rawRequestId && rawRequestId.length > 0
        ? rawRequestId.slice(0, 128)
        : undefined;

    return this.prisma.$transaction(async (tx) => {
      // Upsert itinerary for dayNumber
      const itinerary = await tx.itinerary.upsert({
        where: { tripId_dayNumber: { tripId, dayNumber: data.dayNumber } },
        create: { tripId, dayNumber: data.dayNumber },
        update: {},
      });

      if (effectiveClientRequestId) {
        const existing = await tx.itineraryItem.findFirst({
          where: {
            itineraryId: itinerary.id,
            clientRequestId: effectiveClientRequestId,
          },
          include: {
            place: { select: { id: true, name: true, address: true } },
          },
        });
        if (existing) {
          return {
            ...existing,
            dayNumber: itinerary.dayNumber,
          };
        }
      }

      // Compute orderIndex from MAX(orderIndex) + 1 to avoid collisions after deletions
      const lastItem = await tx.itineraryItem.findFirst({
        where: { itineraryId: itinerary.id },
        orderBy: { orderIndex: 'desc' },
        select: { orderIndex: true },
      });
      const nextOrderIndex = (lastItem?.orderIndex ?? 0) + 1;

      try {
        const item = await tx.itineraryItem.create({
          data: {
            itineraryId: itinerary.id,
            placeId: data.placeId,
            createdByUserId: userId,
            ...(effectiveClientRequestId
              ? { clientRequestId: effectiveClientRequestId }
              : {}),
            orderIndex: nextOrderIndex,
            startTime: data.startTime,
            endTime: data.endTime,
            activity: data.activity.trim(),
            notes: data.notes?.trim(),
            estimatedCost: data.estimatedCost,
            transportMode: data.transportMode,
          },
          include: {
            place: { select: { id: true, name: true, address: true } },
          },
        });

        return {
          ...item,
          dayNumber: itinerary.dayNumber,
        };
      } catch (error) {
        const code =
          typeof error === 'object' && error !== null && 'code' in error
            ? (error as { code?: unknown }).code
            : undefined;
        if (code === 'P2002' && effectiveClientRequestId) {
          const existing = await tx.itineraryItem.findFirst({
            where: {
              itineraryId: itinerary.id,
              clientRequestId: effectiveClientRequestId,
            },
            include: {
              place: { select: { id: true, name: true, address: true } },
            },
          });
          if (existing) {
            return {
              ...existing,
              dayNumber: itinerary.dayNumber,
            };
          }
        }
        throw error;
      }
    });
  }

  // PUT /trips/:id/itinerary/reorder — sắp xếp lại thứ tự hoạt động trong lịch trình (WP-TRIP-01)
  async reorderItineraryItems(
    tripId: string,
    userId: string,
    dto: ReorderItineraryDto,
  ) {
    const trip = await this.prisma.trip.findFirst({
      where: { id: tripId, deletedAt: null },
    });
    if (!trip) {
      throw new NotFoundException('Chuyến đi không tồn tại');
    }
    if (trip.userId !== userId) {
      throw new ForbiddenException('Chỉ chủ chuyến đi mới có quyền sắp xếp lịch trình');
    }
    if (trip.status === TripStatus.CANCELLED) {
      throw new BadRequestException('Chuyến đi đã hủy không thể chỉnh sửa lịch trình');
    }
    if (!dto.items || !Array.isArray(dto.items) || dto.items.length === 0) {
      throw new BadRequestException('Danh sách hoạt động sắp xếp không được để trống');
    }

    const seenItemIds = new Set<string>();
    for (const entry of dto.items) {
      if (seenItemIds.has(entry.itemId)) {
        throw new BadRequestException('Danh sách itemId bị trùng lặp');
      }
      seenItemIds.add(entry.itemId);
    }

    await this.prisma.$transaction(async (tx) => {
      const existingTripItems = await tx.itineraryItem.findMany({
        where: { itinerary: { tripId } },
        select: {
          id: true,
          itineraryId: true,
          itinerary: { select: { dayNumber: true } },
        },
      });

      const existingById = new Map(
        existingTripItems.map((row) => [row.id, row]),
      );

      const submittedByItinerary = new Map<
        string,
        Array<{ itemId: string; orderIndex: number }>
      >();

      for (const entry of dto.items) {
        const existing = existingById.get(entry.itemId);
        if (!existing) {
          throw new NotFoundException('Hoạt động không tồn tại trong lịch trình');
        }
        if (
          dto.dayNumber !== undefined &&
          existing.itinerary.dayNumber !== dto.dayNumber
        ) {
          throw new BadRequestException(
            `Hoạt động "${entry.itemId}" không thuộc ngày ${dto.dayNumber}`,
          );
        }
        const list = submittedByItinerary.get(existing.itineraryId) ?? [];
        list.push(entry);
        submittedByItinerary.set(existing.itineraryId, list);
      }

      for (const [itineraryId, submittedList] of submittedByItinerary.entries()) {
        const totalInDay = existingTripItems.filter(
          (row) => row.itineraryId === itineraryId,
        ).length;
        if (submittedList.length !== totalInDay) {
          throw new BadRequestException(
            'Phải gửi đầy đủ tất cả hoạt động trong ngày khi sắp xếp lại thứ tự',
          );
        }
        const sortedIndices = submittedList
          .map((x) => x.orderIndex)
          .sort((a, b) => a - b);
        for (let idx = 0; idx < sortedIndices.length; idx++) {
          if (sortedIndices[idx] !== idx + 1) {
            throw new BadRequestException(
              'Thứ tự orderIndex trong mỗi ngày phải liên tục từ 1 đến N',
            );
          }
        }
      }

      for (const entry of dto.items) {
        await tx.itineraryItem.update({
          where: { id: entry.itemId },
          data: { orderIndex: entry.orderIndex },
        });
      }
    });

    return this.findById(tripId, userId);
  }

  // DELETE /trips/:id/itinerary/:itemId
  async removeItineraryItem(tripId: string, itemId: string, userId: string) {
    await this.findById(tripId, userId);

    const item = await this.prisma.itineraryItem.findFirst({
      where: { id: itemId, itinerary: { tripId } },
    });
    if (!item) {
      throw new NotFoundException('Hoạt động không tồn tại trong lịch trình');
    }

    await this.prisma.itineraryItem.delete({ where: { id: itemId } });
    return { message: 'Đã xóa hoạt động khỏi lịch trình' };
  }

  // POST /trips/:id/members
  async addMember(tripId: string, ownerId: string, memberEmail: string) {
    const trip = await this.prisma.trip.findFirst({
      where: { id: tripId, userId: ownerId, deletedAt: null },
    });
    if (!trip) {
      throw new ForbiddenException('Chỉ chủ chuyến đi mới có thể mời thành viên');
    }

    const normalizedEmail = memberEmail.trim().toLowerCase();
    const member = await this.prisma.user.findUnique({
      where: { email: normalizedEmail },
    });
    if (!member || member.deletedAt) {
      throw new NotFoundException(`Không tìm thấy user: ${normalizedEmail}`);
    }

    try {
      return await this.prisma.tripMember.create({
        data: { tripId, userId: member.id, role: 'member' },
        include: {
          user: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true, avatar: true } },
            },
          },
        },
      });
    } catch {
      throw new BadRequestException('User này đã là thành viên của chuyến đi');
    }
  }

  private readonly _bulkSaveInFlight = new Map<string, Promise<any>>();
  private readonly _bulkSaveRecent = new Map<
    string,
    { expiresAt: number; result: any }
  >();

  private _formatDotVnd(amount: number): string {
    return Math.max(0, Math.trunc(amount))
      .toString()
      .replace(/\B(?=(\d{3})+(?!\d))/g, '.');
  }

  private _extractPromptDayIntent(rawPrompt?: string): {
    days: number;
    source: 'EXPLICIT_SINGLE_SESSION' | 'EXPLICIT_PROMPT_DAYS';
  } | null {
    if (!rawPrompt || !rawPrompt.trim()) return null;
    const text = rawPrompt.trim().toLowerCase();
    const folded = text
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '')
      .replace(/đ/g, 'd')
      .replace(/\s+/g, ' ');

    const wordMap: Record<string, number> = {
      'một': 1,
      mot: 1,
      hai: 2,
      ba: 3,
      'bốn': 4,
      bon: 4,
      'tư': 4,
      tu: 4,
      'năm': 5,
      nam: 5,
      'sáu': 6,
      sau: 6,
      'bảy': 7,
      bay: 7,
      'tám': 8,
      tam: 8,
      'chín': 9,
      chin: 9,
      'mười': 10,
      muoi: 10,
      'mười một': 11,
      'muoi mot': 11,
      'mười hai': 12,
      'muoi hai': 12,
      'mười ba': 13,
      'muoi ba': 13,
      'mười bốn': 14,
      'muoi bon': 14,
    };

    // 1) Compact "3N2Đ" / "2N1D" form
    const mCompact = folded.match(/\b(\d{1,2})\s*n\s*\d{1,2}\s*d\b/);
    if (mCompact) {
      const n = Math.min(14, Math.max(1, Number(mCompact[1])));
      return { days: n, source: 'EXPLICIT_PROMPT_DAYS' };
    }

    // 2) Explicit "<number|word> ngày" (excluding "mỗi ngày", "hàng ngày", "trong ngày")
    const explicitDayRegex =
      /(?:^|[^\p{L}\p{N}])(mười\s+(?:một|hai|ba|bốn)|\d{1,2}|một|hai|ba|bốn|tư|năm|sáu|bảy|tám|chín|mười)\s*ngày\b/giu;
    for (const m of text.matchAll(explicitDayRegex)) {
      const prefixStart = Math.max(0, (m.index ?? 0) - 8);
      const before = text.slice(prefixStart, (m.index ?? 0) + 1);
      if (/(?:mỗi|hàng|thường)\s*$/iu.test(before.trim())) {
        continue;
      }
      if (/trong\s*$/iu.test(before.trim()) && (m[1] === 'một' || m[1] === '1')) {
        return { days: 1, source: 'EXPLICIT_SINGLE_SESSION' };
      }
      const token = m[1].replace(/\s+/g, ' ').trim();
      const n = /^\d+$/.test(token) ? Number(token) : wordMap[token];
      if (typeof n === 'number' && n >= 1) {
        return { days: Math.min(14, n), source: 'EXPLICIT_PROMPT_DAYS' };
      }
    }

    const foldedDayRegex =
      /(?:^|[^a-z0-9])(muoi\s+(?:mot|hai|ba|bon)|\d{1,2}|mot|hai|ba|bon|tu|nam|sau|bay|tam|chin|muoi)\s*ngay\b/gi;
    for (const m of folded.matchAll(foldedDayRegex)) {
      const prefixStart = Math.max(0, (m.index ?? 0) - 8);
      const before = folded.slice(prefixStart, (m.index ?? 0) + 1);
      if (/(?:moi|hang|thuong)\s*$/i.test(before.trim())) {
        continue;
      }
      if (/trong\s*$/i.test(before.trim()) && (m[1] === 'mot' || m[1] === '1')) {
        return { days: 1, source: 'EXPLICIT_SINGLE_SESSION' };
      }
      const token = m[1].replace(/\s+/g, ' ').trim();
      const n = /^\d+$/.test(token) ? Number(token) : wordMap[token];
      if (typeof n === 'number' && n >= 1) {
        return { days: Math.min(14, n), source: 'EXPLICIT_PROMPT_DAYS' };
      }
    }

    // 3) Single-session / half-day expressions ("một buổi sáng", "1 buổi chiều", "nửa ngày", "đi về trong ngày")
    // Guard: never match if prompt expresses multi-day repetition ("mỗi sáng", "mỗi ngày", "hàng ngày").
    const hasRepetition =
      /\b(?:mỗi|hàng)\s+(?:ngày|sáng|trưa|chiều|tối|buổi)\b/iu.test(text) ||
      /\b(?:moi|hang)\s+(?:ngay|sang|trua|chieu|toi|buoi)\b/i.test(folded);
    if (!hasRepetition) {
      const singleSessionVi =
        /(?:^|[^\p{L}\p{N}])(?:(?:một|1)\s+buổi(?:\s+(?:sáng|trưa|chiều|tối))?|nửa\s+ngày|(?:đi(?:\s+về)?|gói\s+gọn|chỉ)\s+trong\s+(?:một\s+|1\s+)?ngày|chỉ\s+(?:một|1)\s+(?:sáng|trưa|chiều|tối|buổi))\b/iu;
      const singleSessionFolded =
        /(?:^|[^a-z0-9])(?:(?:mot|1)\s+buoi(?:\s+(?:sang|trua|chieu|toi))?|nua\s+ngay|(?:di(?:\s+ve)?|goi\s+gon|chi)\s+trong\s+(?:mot\s+|1\s+)?ngay|chi\s+(?:mot|1)\s+(?:sang|trua|chieu|toi|buoi))\b/i;
      if (singleSessionVi.test(text) || singleSessionFolded.test(folded)) {
        return { days: 1, source: 'EXPLICIT_SINGLE_SESSION' };
      }
    }

    // IMPORTANT: A time window alone (e.g. "09:00-10:30") is NEVER enough to infer a 1-day trip.
    return null;
  }

  private _extractPromptConstraints(rawPrompt?: string): {
    partySize?: number;
    partyDescription?: string;
    timeWindowStart?: string;
    timeWindowEnd?: string;
    budget?: number;
    interests: string[];
  } {
    const out: {
      partySize?: number;
      partyDescription?: string;
      timeWindowStart?: string;
      timeWindowEnd?: string;
      budget?: number;
      interests: string[];
    } = { interests: [] };
    if (!rawPrompt || !rawPrompt.trim()) return out;

    const lower = rawPrompt.trim().toLowerCase();
    const parsedParty = parseTravelerAudienceContext({ rawPrompt });
    if (parsedParty.hasAnyPartyMention) {
      out.partySize = parsedParty.partySize;
      out.partyDescription =
        parsedParty.canonicalPartyDescription ?? `${parsedParty.partySize} người`;
    }

    const timeMatch =
      lower.match(
        /từ\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ)?\s*(?:đến|tới|[-–—~])\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ)?/,
      ) ||
      lower.match(
        /\b(\d{1,2})[:h](\d{2})\s*(?:đến|tới|[-–—~])\s*(\d{1,2})[:h](\d{2})\b/,
      ) ||
      lower.match(
        /\b(\d{1,2})\s*(?:h|giờ)\s*(?:đến|tới|[-–—~])\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ)?\b/,
      );
    if (timeMatch) {
      const sh = Number(timeMatch[1]);
      const sm = timeMatch.length >= 5 ? Number(timeMatch[2] || 0) : 0;
      const eh = Number(timeMatch.length >= 5 ? timeMatch[3] : timeMatch[2]);
      const em = Number((timeMatch.length >= 5 ? timeMatch[4] : timeMatch[3]) || 0);
      if (sh >= 0 && sh <= 23 && sm >= 0 && sm <= 59 && eh >= 0 && eh <= 23 && em >= 0 && em <= 59) {
        out.timeWindowStart = `${String(sh).padStart(2, '0')}:${String(sm).padStart(2, '0')}`;
        out.timeWindowEnd = `${String(eh).padStart(2, '0')}:${String(em).padStart(2, '0')}`;
      }
    }

    const parsedBudget = extractPromptBudgetVnd(rawPrompt);
    if (typeof parsedBudget === 'number' && parsedBudget > 0) {
      out.budget = parsedBudget;
    }

    const interestPairs: Array<[string[], string]> = [
      [['bảo tàng', 'museum'], 'museum'],
      [['văn hóa', 'lịch sử', 'di tích', 'chùa', 'đền'], 'culture'],
      [['biển', 'bãi tắm', 'đảo'], 'beach'],
      [['ẩm thực', 'ăn uống', 'quán ăn', 'đặc sản'], 'food'],
      [['thiên nhiên', 'núi', 'hang động', 'vịnh'], 'nature'],
      [['chụp ảnh', 'check-in', 'sống ảo'], 'photography'],
      [['chợ', 'mua sắm'], 'shopping'],
    ];
    for (const [kws, tag] of interestPairs) {
      if (kws.some((kw) => lower.includes(kw)) && !out.interests.includes(tag)) {
        out.interests.push(tag);
      }
    }
    return out;
  }

  // POST /trips/:id/ai-plan — Tạo bản xem trước lịch trình AI (chưa lưu DB)
  async planTripWithAi(
    tripId: string,
    userId: string,
    customOptions?: PlanTripDto,
    requestId?: string,
  ) {
    const effectiveRequestId =
      requestId && requestId.trim().length > 0 ? requestId.trim() : randomUUID();
    const trip = await this.findById(tripId, userId);

    const destinationName = trip.destination?.name || trip.title;
    if (!destinationName || destinationName.trim().length === 0) {
      throw new BadRequestException('Chuyến đi cần có tên hoặc điểm đến để lập lịch trình');
    }

    const promptDayIntent = this._extractPromptDayIntent(customOptions?.additionalPrompt);
    let days = 3;
    let dayCountSource:
      | 'EXPLICIT_SINGLE_SESSION'
      | 'EXPLICIT_PROMPT_DAYS'
      | 'TRIP_DATE_RANGE'
      | 'EXISTING_ITINERARY_DAYS'
      | 'DEFAULT_DATELESS_3_DAYS' = 'DEFAULT_DATELESS_3_DAYS';

    if (
      typeof customOptions?.daysOverride === 'number' &&
      Number.isInteger(customOptions.daysOverride) &&
      customOptions.daysOverride >= 1
    ) {
      days = Math.min(14, customOptions.daysOverride);
      dayCountSource =
        promptDayIntent?.source ?? 'EXPLICIT_PROMPT_DAYS';
    } else if (promptDayIntent) {
      days = Math.min(14, Math.max(1, promptDayIntent.days));
      dayCountSource = promptDayIntent.source;
    } else if (trip.startDate && trip.endDate) {
      const diffTime = Math.abs(
        new Date(trip.endDate).getTime() - new Date(trip.startDate).getTime(),
      );
      days = Math.max(1, Math.round(diffTime / (1000 * 60 * 60 * 24)) + 1);
      dayCountSource = 'TRIP_DATE_RANGE';
    } else if (trip.itineraries && trip.itineraries.length > 0) {
      days = trip.itineraries.length;
      dayCountSource = 'EXISTING_ITINERARY_DAYS';
    }
    if (days > 14) days = 14;

    const extracted = this._extractPromptConstraints(customOptions?.additionalPrompt);
    const audienceContext = parseTravelerAudienceContext({
      partySize: customOptions?.partySize ?? null,
      partyDescription: customOptions?.partyDescription ?? null,
      rawPrompt: customOptions?.additionalPrompt ?? null,
    });
    const effectivePartySize = audienceContext.hasAnyPartyMention
      ? audienceContext.partySize
      : (customOptions?.partySize ?? extracted.partySize);
    const effectivePartyDescription =
      audienceContext.canonicalPartyDescription ||
      customOptions?.partyDescription?.trim() ||
      extracted.partyDescription ||
      (effectivePartySize ? `${effectivePartySize} người` : undefined);
    const effectiveTimeStart = normalizeHhmmOrUndefined(
      customOptions?.timeWindowStart?.trim() || extracted.timeWindowStart,
    );
    const effectiveTimeEnd = normalizeHhmmOrUndefined(
      customOptions?.timeWindowEnd?.trim() || extracted.timeWindowEnd,
    );
    let winStartMin: number | null = null;
    let winEndMin: number | null = null;
    if (effectiveTimeStart || effectiveTimeEnd) {
      winStartMin = effectiveTimeStart ? parseStrictHhmm(effectiveTimeStart) : null;
      winEndMin = effectiveTimeEnd ? parseStrictHhmm(effectiveTimeEnd) : null;
      if (winStartMin === null || winEndMin === null || winStartMin >= winEndMin) {
        throw new BadRequestException(
          'Khung giờ yêu cầu không hợp lệ (giờ kết thúc phải sau giờ bắt đầu). Vui lòng thử lại.',
        );
      }
    }
    const hasStrictTimeWindow =
      winStartMin !== null && winEndMin !== null && winStartMin < winEndMin;

    let verifiedContextPlace: VerifiedPlaceConstraintInfo | null = null;
    let verifiedContextPlaceSources: PlaceProvenanceSourceRow[] = [];
    const rawContextPlaceId = customOptions?.contextPlaceId?.trim();
    if (rawContextPlaceId && UUID_LIKE_RE.test(rawContextPlaceId)) {
      const ctxRows = await this.prisma.place.findMany({
        where: {
          id: { in: [rawContextPlaceId] },
          ...(trip.destinationId ? { destinationId: trip.destinationId } : {}),
          deletedAt: null,
          placeSources: { some: {} },
        },
        select: {
          id: true,
          name: true,
          nameEn: true,
          openingHours: true,
          placeSources: { select: { sourceName: true, rawData: true } },
        },
      });
      const ctxMatch = (ctxRows ?? [])[0];
      if (ctxMatch) {
        verifiedContextPlace = {
          id: ctxMatch.id,
          name: ctxMatch.name ?? ctxMatch.id,
          nameEn: ctxMatch.nameEn ?? null,
          openingHours: ctxMatch.openingHours ?? null,
        };
        verifiedContextPlaceSources = Array.isArray((ctxMatch as any).placeSources)
          ? ((ctxMatch as any).placeSources as PlaceProvenanceSourceRow[])
          : [];
      }
    }

    const effectiveBudget =
      customOptions?.budgetOverride ?? extracted.budget ?? trip.totalBudget ?? undefined;
    const effectiveInterests = Array.from(
      new Set([
        ...(trip.interests ?? []),
        ...(customOptions?.interestsOverride ?? []),
        ...extracted.interests,
      ]),
    );

    const structuredNotesParts: string[] = [];
    if (
      dayCountSource === 'EXPLICIT_SINGLE_SESSION' ||
      dayCountSource === 'EXPLICIT_PROMPT_DAYS'
    ) {
      structuredNotesParts.push(
        days === 1
          ? 'Số ngày bắt buộc: Đúng 1 ngày duy nhất (chỉ tạo Ngày 1, tuyệt đối không sinh thêm Ngày 2 hay Ngày 3)'
          : `Số ngày bắt buộc theo yêu cầu: Đúng ${days} ngày`,
      );
    }
    if (effectivePartyDescription) {
      structuredNotesParts.push(`Số người: ${effectivePartyDescription}`);
    }
    if (effectiveTimeStart && effectiveTimeEnd) {
      structuredNotesParts.push(
        `Khung giờ bắt buộc trong ngày: ${effectiveTimeStart} - ${effectiveTimeEnd}`,
      );
    }
    if (typeof effectiveBudget === 'number' && effectiveBudget > 0) {
      structuredNotesParts.push(
        `Tổng ngân sách mục tiêu: ${this._formatDotVnd(effectiveBudget)} ${trip.currency || 'VND'}`,
      );
    }
    if (verifiedContextPlace) {
      structuredNotesParts.push(
        `Địa điểm đã xác thực trong ngữ cảnh: ${verifiedContextPlace.name}`,
      );
    }
    if (customOptions?.additionalPrompt?.trim()) {
      structuredNotesParts.push(
        `Yêu cầu gốc từ người dùng: ${customOptions.additionalPrompt.trim()}`,
      );
    }
    const mergedNotes =
      structuredNotesParts.length > 0
        ? structuredNotesParts.join(' | ')
        : customOptions?.additionalPrompt;

    const context = {
      requestId: effectiveRequestId,
      tripId: trip.id,
      destination: destinationName,
      days,
      startDate: trip.startDate ? trip.startDate.toISOString().split('T')[0] : undefined,
      endDate: trip.endDate ? trip.endDate.toISOString().split('T')[0] : undefined,
      budget: effectiveBudget,
      currency: trip.currency || 'VND',
      travelStyle: trip.travelStyle ? trip.travelStyle.toLowerCase() : undefined,
      interests: effectiveInterests,
      notes: mergedNotes,
      ...(effectiveTimeStart ? { timeWindowStart: effectiveTimeStart } : {}),
      ...(effectiveTimeEnd ? { timeWindowEnd: effectiveTimeEnd } : {}),
      ...(verifiedContextPlace
        ? {
            contextPlaceId: verifiedContextPlace.id,
            contextPlaceName: verifiedContextPlace.name,
          }
        : {}),
    };

    const tAiCallStart = performance.now();
    const aiResult = await this.aiProxyService.planWithTripContext(context);
    const nestjsAiCallTotalMs =
      Math.round((performance.now() - tAiCallStart) * 100) / 100;

    const tPostAiStart = performance.now();
    const rawAiDaysArray = Array.isArray(aiResult?.days) ? aiResult.days : [];
    const unfilteredRawDays = rawAiDaysArray.slice(0, days);

    // Deterministic per-activity time-window post-check BEFORE POI/cost classification and total summation
    let rawDays = unfilteredRawDays;
    if (hasStrictTimeWindow && winStartMin !== null && winEndMin !== null) {
      const keptDays: any[] = [];
      for (let dIdx = 0; dIdx < unfilteredRawDays.length; dIdx++) {
        const dayObj = unfilteredRawDays[dIdx];
        const rawItemsList = Array.isArray(dayObj?.items) ? dayObj.items : [];
        const keptItems: any[] = [];
        for (const itm of rawItemsList) {
          const sNorm = normalizeHhmmOrUndefined(itm?.start_time ?? itm?.startTime);
          const eNorm = normalizeHhmmOrUndefined(itm?.end_time ?? itm?.endTime);
          const sMin = sNorm ? parseStrictHhmm(sNorm) : null;
          const eMin = eNorm ? parseStrictHhmm(eNorm) : null;
          if (
            sMin === null ||
            eMin === null ||
            sMin >= eMin ||
            sMin < winStartMin ||
            eMin > winEndMin
          ) {
            continue;
          }
          keptItems.push({
            ...itm,
            start_time: sNorm,
            end_time: eNorm,
            order_index: keptItems.length + 1,
          });
        }
        if (keptItems.length > 0) {
          keptDays.push({
            ...dayObj,
            day_number: keptDays.length + 1,
            items: keptItems,
          });
        }
      }
      if (keptDays.length === 0) {
        throw new UnprocessableEntityException(
          `Không tìm được phương án lịch trình hợp lệ nằm trọn trong khung giờ ${effectiveTimeStart} - ${effectiveTimeEnd}. Vui lòng thử lại hoặc điều chỉnh khung giờ.`,
        );
      }
      rawDays = keptDays;
    }

    const tPlaceResStart = performance.now();
    const {
      byId: placesById,
      destPlacesList,
      placeSourcesById,
    } = await this._resolveVerifiedPlacesForPreview(
      trip.destinationId,
      rawDays,
      destinationName,
      verifiedContextPlace,
    );
    if (verifiedContextPlace && !placeSourcesById.has(verifiedContextPlace.id)) {
      placeSourcesById.set(verifiedContextPlace.id, verifiedContextPlaceSources);
    }
    const nestjsPlaceResolutionMs =
      Math.round((performance.now() - tPlaceResStart) * 100) / 100;

    // Deterministic cost & schedule validation without coercing null/missing prices to 0
    let knownCostTotal = 0;
    let verifiedPlaceCostTotal = 0;
    let unverifiedAiEstimatedCostTotal = 0;
    let verifiedPlaceCostItemCount = 0;
    let verifiedFreeItemCount = 0;
    let unverifiedAiEstimatedItemCount = 0;
    let totalUnknownCostItems = 0;
    let totalItemsCount = 0;

    const intermediateDays = rawDays.map((day: any, dayIdx: number) => {
      const dayNumber =
        typeof day?.day_number === 'number'
          ? day.day_number
          : typeof day?.dayNumber === 'number'
            ? day.dayNumber
            : dayIdx + 1;
      let dayCost = 0;
      let dayUnknownCostCount = 0;
      const dayRawItems = Array.isArray(day?.items) ? day.items : [];

      const preparedRawItems = dayRawItems.map(
        (item: any, itemIdx: number) => {
          totalItemsCount += 1;
          const rawCost =
            item?.estimated_cost !== undefined
              ? item.estimated_cost
              : item?.estimatedCost;
          let estimatedCost: number | null = null;
          if (typeof rawCost === 'number' && Number.isFinite(rawCost)) {
            estimatedCost = Math.max(0, Math.trunc(rawCost));
            dayCost += estimatedCost;
          } else {
            dayUnknownCostCount += 1;
          }

          const rawPlaceId = item?.place_id ?? item?.placeId;
          const rawPlaceName =
            typeof (item?.place_name ?? item?.placeName) === 'string'
              ? (item.place_name ?? item.placeName).trim()
              : undefined;
          const startTime =
            typeof (item?.start_time ?? item?.startTime) === 'string' &&
            (item.start_time ?? item.startTime).trim().length > 0
              ? (item.start_time ?? item.startTime).trim()
              : undefined;
          const endTime =
            typeof (item?.end_time ?? item?.endTime) === 'string' &&
            (item.end_time ?? item.endTime).trim().length > 0
              ? (item.end_time ?? item.endTime).trim()
              : undefined;
          const activity = item?.activity || `Hoạt động ${itemIdx + 1}`;

          const resolvedPlaceId = this._resolveSinglePreviewItemPlaceId({
            rawPlaceId,
            rawPlaceName,
            activity,
            dayItemsCount: dayRawItems.length,
            destinationName,
            placesById,
            destPlacesList,
            verifiedContextPlace,
          });

          return {
            item,
            itemIdx,
            estimatedCost,
            resolvedPlaceId,
            rawPlaceName,
            startTime,
            endTime,
            activity,
          };
        },
      );

      const dayClassifications = classifyItineraryDayItemsCostProvenance({
        mode: 'PREVIEW',
        items: preparedRawItems.map((entry) => ({
          estimatedCost: entry.estimatedCost,
          resolvedPlaceId: entry.resolvedPlaceId,
          placeSources: entry.resolvedPlaceId
            ? (placeSourcesById.get(entry.resolvedPlaceId) ?? [])
            : null,
          activity: entry.activity,
          startTime: entry.startTime,
          endTime: entry.endTime,
          notes: entry.item?.notes,
        })),
        previewAudienceContext: audienceContext,
        rawPrompt: customOptions?.additionalPrompt ?? null,
      });

      const items = preparedRawItems.map((entry, idx) => {
        const classified = dayClassifications[idx];
        if (classified.costStatus === 'VERIFIED' && entry.estimatedCost !== null) {
          verifiedPlaceCostTotal += entry.estimatedCost;
          verifiedPlaceCostItemCount += 1;
          if (classified.isVerifiedFree) {
            verifiedFreeItemCount += 1;
          }
        } else if (
          classified.costStatus === 'ESTIMATED' &&
          entry.estimatedCost !== null
        ) {
          unverifiedAiEstimatedCostTotal += entry.estimatedCost;
          unverifiedAiEstimatedItemCount += 1;
        }

        const effectiveNotes = attachVerifiedProvenanceNote(
          entry.item?.notes,
          classified.provenanceNoteTag,
        );

        return {
          orderIndex:
            entry.item?.order_index ?? entry.item?.orderIndex ?? entry.itemIdx + 1,
          startTime: entry.startTime,
          endTime: entry.endTime,
          activity: entry.activity,
          placeId: entry.resolvedPlaceId,
          placeName:
            (entry.resolvedPlaceId
              ? placesById.get(entry.resolvedPlaceId)?.name
              : undefined) ?? entry.rawPlaceName,
          notes: effectiveNotes,
          estimatedCost: entry.estimatedCost,
          costStatus: classified.costStatus,
          costBadgeVi: classified.costBadgeVi,
          isVerifiedFree: classified.isVerifiedFree,
          costSourceVerified: classified.costSourceVerified,
          verifiedSourceUrl: classified.verifiedSourceUrl,
          transportMode: entry.item?.transport_mode ?? entry.item?.transportMode,
        };
      });

      knownCostTotal += dayCost;
      totalUnknownCostItems += dayUnknownCostCount;

      // Anchor Preview day dates strictly to trip.startDate when the trip has dates;
      // when trip.startDate is null (dateless trip), omit day.date so Preview and
      // persisted itinerary stay 100% consistent without hallucinated or non-ISO dates.
      const normalizedDayDate =
        trip.startDate != null
          ? (resolveEffectiveDayDateIso(null, trip.startDate, dayNumber) ?? undefined)
          : undefined;

      return {
        dayNumber,
        ...(normalizedDayDate ? { date: normalizedDayDate } : {}),
        title: day?.title || `Ngày ${dayNumber}`,
        dayCost,
        unknownCostItemCount: dayUnknownCostCount,
        items,
      };
    });

    const tEvalStart = performance.now();
    const constraintEval = evaluateItineraryDays(
      intermediateDays,
      placesById,
      trip.startDate,
      hasStrictTimeWindow
        ? { start: effectiveTimeStart, end: effectiveTimeEnd }
        : null,
    );
    const nestjsConstraintEvalMs =
      Math.round((performance.now() - tEvalStart) * 100) / 100;

    const processedDays = intermediateDays.map((day) => ({
      ...day,
      items: day.items.map((item: any, itemIdx: number) => {
        const evalRes = constraintEval.perDayItemResults.get(
          `${day.dayNumber}:${itemIdx}`,
        );
        return {
          ...item,
          openingHoursStatus: evalRes?.openingHoursStatus ?? 'UNKNOWN',
          violations: evalRes?.violations ?? [],
        };
      }),
    }));

    const costStatus: 'COMPLETE' | 'PARTIAL_UNKNOWN' | 'ALL_UNKNOWN' =
      totalUnknownCostItems === 0
        ? 'COMPLETE'
        : totalUnknownCostItems === totalItemsCount
          ? 'ALL_UNKNOWN'
          : 'PARTIAL_UNKNOWN';

    const resolvedTotalBudget = effectiveBudget ?? null;
    const hasBudget =
      typeof resolvedTotalBudget === 'number' && resolvedTotalBudget > 0;
    const isOverBudget = hasBudget ? knownCostTotal > resolvedTotalBudget : false;
    const hasSufficientBudgetBasis = hasBudget && totalUnknownCostItems === 0;
    const variance = hasBudget
      ? isOverBudget || hasSufficientBudgetBasis
        ? resolvedTotalBudget - knownCostTotal
        : null
      : totalUnknownCostItems === 0
        ? 0
        : null;

    const costProvenanceBreakdown: CostProvenanceBreakdown = {
      verifiedPlaceCostTotal,
      verifiedPlaceCostItemCount,
      verifiedFreeItemCount,
      unverifiedAiEstimatedCostTotal,
      unverifiedAiEstimatedItemCount,
      unknownCostItemCount: totalUnknownCostItems,
    };

    const budgetSummaryText = formatCostProvenanceSummaryVi(
      costProvenanceBreakdown,
      {
        totalBudget: resolvedTotalBudget,
        isOverBudget,
        knownCostTotal,
      },
    );

    const nestjsPostAiScheduleValidationMs =
      Math.round((performance.now() - tPostAiStart) * 100) / 100;

    const upstreamTiming = aiResult?.timing_telemetry;
    const fastapiPostAiMs =
      typeof upstreamTiming?.post_ai_schedule_validation_ms === 'number'
        ? upstreamTiming.post_ai_schedule_validation_ms
        : 0;
    const timingTelemetry = {
      requestId: upstreamTiming?.request_id || effectiveRequestId,
      nestjsAiCallTotalMs,
      fastapiTotalMs:
        typeof upstreamTiming?.fastapi_total_ms === 'number'
          ? upstreamTiming.fastapi_total_ms
          : null,
      fastapiRagRetrievalMs:
        typeof upstreamTiming?.rag_retrieval_ms === 'number'
          ? upstreamTiming.rag_retrieval_ms
          : 0,
      modelAttempts: Array.isArray(upstreamTiming?.model_attempts)
        ? upstreamTiming.model_attempts.map((a: any) => ({
            attempt: a.attempt,
            startedOffsetMs: a.started_offset_ms,
            durationMs: a.duration_ms,
            status: a.status,
            errorCode: a.error_code ?? null,
          }))
        : [],
      modelTotalMs:
        typeof upstreamTiming?.model_total_ms === 'number'
          ? upstreamTiming.model_total_ms
          : null,
      retryCount:
        typeof upstreamTiming?.retry_count === 'number'
          ? upstreamTiming.retry_count
          : 0,
      retryWaitMs:
        typeof upstreamTiming?.retry_wait_ms === 'number'
          ? upstreamTiming.retry_wait_ms
          : 0,
      fastapiPostAiScheduleValidationMs: fastapiPostAiMs,
      nestjsPlaceResolutionMs,
      nestjsConstraintEvalMs,
      nestjsPostAiScheduleValidationMs,
      totalPostAiScheduleValidationMs:
        Math.round((fastapiPostAiMs + nestjsPostAiScheduleValidationMs) * 100) / 100,
    };

    this.logger.log(`[C4_PREVIEW_TIMING] ${JSON.stringify(timingTelemetry)}`);

    const isDefaultOrAmbiguousDayCount =
      dayCountSource === 'DEFAULT_DATELESS_3_DAYS' ||
      dayCountSource === 'EXISTING_ITINERARY_DAYS';
    const dayCountNoticeVi =
      dayCountSource === 'DEFAULT_DATELESS_3_DAYS'
        ? `Dự kiến ${processedDays.length} ngày (mặc định do chuyến chưa chọn ngày và yêu cầu chưa nêu số ngày). Ghi rõ "một buổi sáng" hoặc "1 ngày" nếu chỉ đi trong ngày.`
        : dayCountSource === 'EXISTING_ITINERARY_DAYS'
          ? `Dự kiến ${processedDays.length} ngày (giữ theo lịch hiện có do yêu cầu chưa nêu số ngày mới). Ghi rõ "một buổi sáng" hoặc số ngày cụ thể nếu muốn đổi.`
          : dayCountSource === 'TRIP_DATE_RANGE'
            ? `Số ngày lập lịch: ${processedDays.length} ngày (theo ngày đi – ngày về của chuyến).`
            : `Số ngày lập lịch: ${processedDays.length} ngày (theo đúng yêu cầu của bạn).`;

    return {
      requestId: timingTelemetry.requestId,
      tripId: trip.id,
      destination: destinationName,
      totalDays: processedDays.length,
      dayCountSource,
      isDefaultDayCount: isDefaultOrAmbiguousDayCount,
      dayCountNoticeVi,
      overview: aiResult.overview || `Lịch trình khám phá ${destinationName}`,
      bestTimeToVisit: aiResult.best_time_to_visit || 'Quanh năm',
      generalTips: aiResult.general_tips || [],
      preservedContext: {
        partySize: effectivePartySize ?? null,
        partyDescription: effectivePartyDescription ?? null,
        timeWindowStart: effectiveTimeStart ?? null,
        timeWindowEnd: effectiveTimeEnd ?? null,
        totalBudget: resolvedTotalBudget,
        interests: effectiveInterests,
        ...(verifiedContextPlace
          ? {
              contextPlaceId: verifiedContextPlace.id,
              contextPlaceName: verifiedContextPlace.name,
            }
          : {}),
      },
      budgetAnalysis: {
        totalBudget: resolvedTotalBudget,
        estimatedCost: knownCostTotal,
        knownCostTotal,
        unknownCostItemCount: totalUnknownCostItems,
        costStatus,
        hasSufficientBudgetBasis,
        currency: trip.currency,
        isOverBudget,
        variance,
        summaryText: budgetSummaryText,
        costProvenanceBreakdown,
      },
      timingTelemetry,
      scheduleViolations: constraintEval.violations,
      hasScheduleViolations: constraintEval.violations.length > 0,
      canApply: constraintEval.violations.length === 0,
      days: processedDays,
    };
  }

  // POST /trips/:id/itinerary/bulk — Lưu toàn bộ lịch trình vào DB (atomic transaction + idempotent double-tap guard)
  async bulkSaveItinerary(
    tripId: string,
    userId: string,
    dto: BulkItineraryDto,
    idempotencyKey?: string,
  ) {
    const rawKey = dto.clientRequestId?.trim() || idempotencyKey?.trim();
    const dedupeKey =
      rawKey && rawKey.length > 0 ? `${userId}:${tripId}:${rawKey.slice(0, 128)}` : null;

    const nowMs = Date.now();
    for (const [k, v] of this._bulkSaveRecent.entries()) {
      if (v.expiresAt <= nowMs) this._bulkSaveRecent.delete(k);
    }

    if (dedupeKey) {
      const cached = this._bulkSaveRecent.get(dedupeKey);
      if (cached && cached.expiresAt > nowMs) {
        return cached.result;
      }
      const inFlight = this._bulkSaveInFlight.get(dedupeKey);
      if (inFlight) {
        return inFlight;
      }
    }

    const execPromise = this._executeBulkSaveItinerary(tripId, userId, dto).then(
      (res) => {
        if (dedupeKey) {
          this._bulkSaveRecent.set(dedupeKey, {
            expiresAt: Date.now() + 15 * 60_000,
            result: res,
          });
        }
        return res;
      },
    );

    if (dedupeKey) {
      this._bulkSaveInFlight.set(dedupeKey, execPromise);
    }

    try {
      return await execPromise;
    } finally {
      if (dedupeKey) {
        this._bulkSaveInFlight.delete(dedupeKey);
      }
    }
  }

  private async _executeBulkSaveItinerary(
    tripId: string,
    userId: string,
    dto: BulkItineraryDto,
  ) {
    const trip = await this.prisma.trip.findFirst({
      where: { id: tripId, deletedAt: null },
    });
    if (!trip) {
      throw new NotFoundException('Chuyến đi không tồn tại');
    }
    if (trip.userId !== userId) {
      throw new ForbiddenException('Chỉ chủ chuyến đi mới có quyền lưu lịch trình');
    }

    if (!dto.days || !Array.isArray(dto.days) || dto.days.length === 0) {
      throw new BadRequestException('Danh sách ngày lịch trình không được để trống');
    }

    const seenDayNumbers = new Set<number>();
    const allPlaceIds: Array<string | undefined | null> = [];
    for (const day of dto.days) {
      if (seenDayNumbers.has(day.dayNumber)) {
        throw new BadRequestException(`Ngày ${day.dayNumber} bị trùng lặp trong lịch trình`);
      }
      seenDayNumbers.add(day.dayNumber);
      for (const item of day.items ?? []) {
        if (item.placeId) {
          allPlaceIds.push(item.placeId);
        }
      }
    }

    const verifiedPlacesById = await this._assertVerifiedPlaces(allPlaceIds);

    // Enforce locked Apply schedule & opening-hours constraints BEFORE any DB write/delete
    const constraintEval = evaluateItineraryDays(
      dto.days,
      verifiedPlacesById,
      trip.startDate,
    );
    if (constraintEval.violations.length > 0) {
      throw new BadRequestException({
        message: `Không thể áp dụng lịch trình do có ${constraintEval.violations.length} mục vi phạm thời gian hoặc giờ mở cửa: ${constraintEval.violations.map((v) => v.message).join(' | ')}`,
        errorCode: 'ITINERARY_SCHEDULE_VIOLATION',
        violations: constraintEval.violations,
      });
    }

    await this.prisma.$transaction(async (tx) => {
      // Row-level lock on PostgreSQL serializes concurrent replaceExisting calls so double-taps never duplicate items
      if (
        (this.prisma as { constructor?: { name?: string } }).constructor?.name !==
          'InMemoryPrismaService' &&
        typeof (tx as { $queryRawUnsafe?: unknown }).$queryRawUnsafe === 'function'
      ) {
        await (
          tx as { $queryRawUnsafe: (sql: string, ...params: unknown[]) => Promise<unknown> }
        ).$queryRawUnsafe(
          'SELECT id FROM trips WHERE id = $1::uuid FOR UPDATE',
          tripId,
        );
      }

      if (dto.replaceExisting !== false) {
        // Delete all existing items and itineraries for this trip
        await tx.itineraryItem.deleteMany({
          where: { itinerary: { tripId } },
        });
        await tx.itinerary.deleteMany({
          where: { tripId },
        });
      }

      for (const day of dto.days) {
        const resolvedIsoDate = resolveEffectiveDayDateIso(
          day.date,
          trip.startDate,
          day.dayNumber,
        );
        const persistedDayDate = resolvedIsoDate
          ? new Date(`${resolvedIsoDate}T00:00:00.000Z`)
          : null;
        const itinerary = await tx.itinerary.upsert({
          where: { tripId_dayNumber: { tripId, dayNumber: day.dayNumber } },
          create: {
            tripId,
            dayNumber: day.dayNumber,
            title: day.title,
            date: persistedDayDate,
          },
          update: {
            title: day.title,
            date: persistedDayDate,
          },
        });

        if (day.items && day.items.length > 0) {
          let existingMaxOrder = 0;
          if (dto.replaceExisting === false) {
            const lastItem = await tx.itineraryItem.findFirst({
              where: { itineraryId: itinerary.id },
              orderBy: { orderIndex: 'desc' },
              select: { orderIndex: true },
            });
            existingMaxOrder = lastItem?.orderIndex ?? 0;
          }

          for (let idx = 0; idx < day.items.length; idx++) {
            const item = day.items[idx];
            const effectiveOrderIndex =
              existingMaxOrder > 0 ? existingMaxOrder + idx + 1 : item.orderIndex;
            await tx.itineraryItem.create({
              data: {
                itineraryId: itinerary.id,
                orderIndex: effectiveOrderIndex,
                activity: item.activity.trim(),
                startTime: item.startTime,
                endTime: item.endTime,
                placeId: item.placeId,
                notes: item.notes?.trim(),
                estimatedCost: item.estimatedCost ?? null,
                transportMode: item.transportMode,
              },
            });
          }
        }
      }

      await tx.trip.update({
        where: { id: tripId },
        data: {
          isAiGenerated: true,
          status: TripStatus.PLANNED,
          ...(typeof dto.totalBudget === 'number' && dto.totalBudget >= 0
            ? { totalBudget: dto.totalBudget }
            : {}),
        },
      });
    });

    return this.findById(tripId, userId);
  }
}
