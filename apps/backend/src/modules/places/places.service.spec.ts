import { NotFoundException } from '@nestjs/common';
import { PrismaService } from '../../prisma/prisma.service';
import { AiProxyService } from '../ai-proxy/ai-proxy.service';
import { foldVietnameseSearch, PlacesService } from './places.service';

describe('PlacesService.findAll diacritic-insensitive search & pagination', () => {
  let placesService: PlacesService;
  let prismaMock: {
    place: {
      findMany: jest.Mock;
      findUnique: jest.Mock;
      count: jest.Mock;
    };
  };

  const samplePlaces = [
    {
      id: '65562a67-84ff-44a0-990d-31917a2a9bd0',
      name: 'Tháp Đồng Hồ',
      nameEn: 'Clock Tower',
      address: 'Hạ Long, Quảng Ninh',
      priceMin: 0,
      priceMax: 0,
      rating: 4.8,
      reviewCount: 2,
      destinationId: 'dest-hl',
      destination: { id: 'dest-hl', name: 'Hạ Long', slug: 'ha-long', province: 'Quảng Ninh' },
      category: { id: 'cat-1', name: 'landmark', icon: null, color: null },
      placeSources: [
        {
          sourceName: 'osm',
          sourceId: 'way/674228542',
          confidenceScore: 0.99,
          rawData: {
            tags: {
              'addr:street': 'Đường 25 Tháng 4',
              'addr:city': 'Hạ Long',
            },
          },
        },
      ],
      _count: { reviews: 2 },
    },
    {
      id: '75562a67-84ff-44a0-990d-31917a2a9bd1',
      name: 'Tháp Bút Hạ Long',
      nameEn: null,
      address: null,
      priceMin: 10000,
      priceMax: 20000,
      rating: 4.5,
      reviewCount: 0,
      destinationId: 'dest-hl',
      destination: { id: 'dest-hl', name: 'Hạ Long', slug: 'ha-long', province: 'Quảng Ninh' },
      category: { id: 'cat-1', name: 'landmark', icon: null, color: null },
      placeSources: [
        {
          sourceName: 'osm',
          sourceId: 'node/1001',
          confidenceScore: 0.9,
          rawData: null,
        },
      ],
      _count: { reviews: 0 },
    },
    {
      id: '85562a67-84ff-44a0-990d-31917a2a9bd2',
      name: 'Bãi Cháy Tháp Vọng Cảnh',
      nameEn: 'Bai Chay Tower',
      address: 'Bãi Cháy, Hạ Long',
      priceMin: null,
      priceMax: null,
      rating: 4.2,
      reviewCount: 1,
      destinationId: 'dest-hl',
      destination: { id: 'dest-hl', name: 'Hạ Long', slug: 'ha-long', province: 'Quảng Ninh' },
      category: { id: 'cat-1', name: 'landmark', icon: null, color: null },
      placeSources: [
        {
          sourceName: 'osm',
          sourceId: 'node/1002',
          confidenceScore: 0.9,
          rawData: null,
        },
      ],
      _count: { reviews: 1 },
    },
    {
      id: '95562a67-84ff-44a0-990d-31917a2a9bd3',
      name: 'Bảo tàng Quảng Ninh',
      nameEn: 'Quang Ninh Museum',
      address: 'Trần Quốc Nghiễn, Hạ Long',
      priceMin: null,
      priceMax: null,
      rating: 4.9,
      reviewCount: 3,
      destinationId: 'dest-hl',
      destination: { id: 'dest-hl', name: 'Hạ Long', slug: 'ha-long', province: 'Quảng Ninh' },
      category: { id: 'cat-2', name: 'museum', icon: null, color: null },
      placeSources: [
        {
          sourceName: 'osm',
          sourceId: 'way/2003',
          confidenceScore: 0.95,
          rawData: null,
        },
      ],
      _count: { reviews: 3 },
    },
  ];

  beforeEach(() => {
    prismaMock = {
      place: {
        findMany: jest.fn().mockResolvedValue(samplePlaces),
        findUnique: jest.fn(),
        count: jest.fn().mockResolvedValue(samplePlaces.length),
      },
    };
    placesService = new PlacesService(
      prismaMock as unknown as PrismaService,
      {} as AiProxyService,
    );
  });

  it('folds Vietnamese accents and đ/Đ consistently', () => {
    expect(foldVietnameseSearch('  Tháp   Đồng Hồ  ')).toBe('thap dong ho');
    expect(foldVietnameseSearch('Đường 25/4')).toBe('duong 25/4');
  });

  it.each(['Thap', 'Thap Dong Ho', 'Tháp Đồng Hồ'])(
    'matches Tháp Đồng Hồ for query "%s" while preserving factual osmAddress',
    async (query) => {
      const result = await placesService.findAll(1, 20, query, undefined, 'dest-hl', true);

      const ids = result.items.map((item) => item.id);
      expect(ids).toContain('65562a67-84ff-44a0-990d-31917a2a9bd0');
      const clockTower = result.items.find(
        (item) => item.id === '65562a67-84ff-44a0-990d-31917a2a9bd0',
      );
      expect(clockTower?.address).toBe('Đường 25 Tháng 4, Hạ Long');
      expect(clockTower).not.toHaveProperty('priceMin');
      expect(clockTower).not.toHaveProperty('priceMax');
    },
  );

  it('returns empty items and total: 0 when search has no matches', async () => {
    const result = await placesService.findAll(1, 20, 'khongtontai');

    expect(result).toEqual({
      items: [],
      total: 0,
      page: 1,
      limit: 20,
      totalPages: 0,
    });
  });

  it('paginates folded search results accurately across pages (total, totalPages, slice)', async () => {
    // 'Thap' matches 3 of the 4 samplePlaces: Tháp Đồng Hồ, Tháp Bút Hạ Long, Bãi Cháy Tháp Vọng Cảnh
    const page1 = await placesService.findAll(1, 2, 'Thap');
    expect(page1.total).toBe(3);
    expect(page1.totalPages).toBe(2);
    expect(page1.items.map((i) => i.id)).toEqual([
      '65562a67-84ff-44a0-990d-31917a2a9bd0',
      '75562a67-84ff-44a0-990d-31917a2a9bd1',
    ]);

    const page2 = await placesService.findAll(2, 2, 'Thap');
    expect(page2.total).toBe(3);
    expect(page2.totalPages).toBe(2);
    expect(page2.items.map((i) => i.id)).toEqual([
      '85562a67-84ff-44a0-990d-31917a2a9bd2',
    ]);
  });

  it('uses database skip/take and count directly when search is omitted', async () => {
    prismaMock.place.findMany.mockResolvedValue(samplePlaces.slice(2, 4));
    prismaMock.place.count.mockResolvedValue(4);

    const result = await placesService.findAll(2, 2, undefined, undefined, 'dest-hl', true);

    expect(prismaMock.place.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        skip: 2,
        take: 2,
      }),
    );
    expect(prismaMock.place.count).toHaveBeenCalledTimes(1);
    expect(result.total).toBe(4);
    expect(result.totalPages).toBe(2);
    expect(result.items).toHaveLength(2);
  });

  it('GAP-06: findById throws NotFoundException with errorCode PLACE_NOT_FOUND for missing, soft-deleted, and unsourced places', async () => {
    const missingId = '99999999-9999-4999-8999-999999999999';
    const deletedId = '88888888-8888-4888-8888-888888888888';
    const unsourcedId = '00000000-0000-4000-8000-000000000999';

    prismaMock.place.findUnique
      .mockResolvedValueOnce(null)
      .mockResolvedValueOnce({
        id: deletedId,
        deletedAt: new Date('2026-11-01T00:00:00.000Z'),
        placeSources: [{ id: 'src-1' }],
      })
      .mockResolvedValueOnce({
        id: unsourcedId,
        deletedAt: null,
        placeSources: [],
      });

    for (const id of [missingId, deletedId, unsourcedId]) {
      let caught: unknown;
      try {
        await placesService.findById(id);
      } catch (err) {
        caught = err;
      }
      expect(caught).toBeInstanceOf(NotFoundException);
      expect((caught as NotFoundException).getResponse()).toMatchObject({
        errorCode: 'PLACE_NOT_FOUND',
      });
    }
  });

  it('W07 Lô 16: findById exposes official operationalProvenance, checkedDate, verified ticket tiers, and missing-field markers for Bảo tàng Quảng Ninh while keeping reviewCount=0 and rating=null', async () => {
    prismaMock.place.findUnique.mockResolvedValueOnce({
      id: '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
      name: 'Bảo tàng Quảng Ninh',
      nameEn: null,
      description: 'Bảo tàng bên đường bao biển Trần Quốc Nghiễn.',
      address: 'Đường Trần Quốc Nghiễn, Phường Hồng Gai, TP. Hạ Long, Quảng Ninh',
      latitude: 20.9486771,
      longitude: 107.0975562,
      priceMin: 10000,
      priceMax: 40000,
      openingHours: 'Hàng ngày: 08:00–12:00, 13:00–17:00',
      rating: 4.7,
      reviewCount: 0,
      deletedAt: null,
      destination: { id: 'dest-hl', name: 'Hạ Long', slug: 'ha-long', province: 'Quảng Ninh' },
      category: { id: 'cat-2', name: 'museum', icon: 'museum', color: '#607D8B' },
      placeSources: [
        {
          id: 'src-osm',
          sourceName: 'osm',
          sourceId: 'node/5395107122',
          confidenceScore: 1,
          rawData: {
            tags: {
              'addr:street': 'Đường Trần Quốc Nghiễn',
              'addr:suburb': 'Phường Hồng Gai',
              'addr:city': 'TP. Hạ Long, Quảng Ninh',
              opening_hours: 'Hàng ngày: 08:00–12:00, 13:00–17:00',
            },
          },
        },
      ],
      reviews: [],
    });

    const detail = await placesService.findById('8f2b5a69-1293-4efe-8fc5-3a74193edd0f');
    expect(detail.reviewCount).toBe(0);
    expect(detail.rating).toBeNull();
    expect(detail).not.toHaveProperty('priceMin');
    expect(detail).not.toHaveProperty('priceMax');
    expect(detail.operationalProvenance).toBeDefined();
    expect(detail.operationalProvenance?.primarySourceUrl).toBe(
      'https://baotangthuvienquangninh.vn/vi',
    );
    expect(detail.operationalProvenance?.checkedDate).toBe('2026-11-27');
    expect(detail.operationalProvenance?.checkedDateDisplay).toBe('27/11/2026');
    expect(detail.operationalProvenance?.ticketPriceSummary).toContain('40.000đ');
    const missingFields = detail.operationalProvenance?.missingOrUnverifiedFields.map(
      (f) => f.field,
    );
    expect(missingFields).toEqual(
      expect.arrayContaining([
        'visitor_reviews',
        'opening_hours_evening_pilot',
        'audio_guide_fee',
        'phone',
      ]),
    );
    expect(detail.images).toEqual([
      'https://thumb.wikimedia.org/wikipedia/commons/thumb/f/f1/Quang_Ninh_Museum_facade_1.jpg/960px-Quang_Ninh_Museum_facade_1.jpg',
    ]);
    expect(detail.enrichmentMeta?.imageAttributions).toEqual([
      expect.objectContaining({
        commonsPageUrl: 'https://commons.wikimedia.org/wiki/File:Quang_Ninh_Museum_facade_1.jpg',
        artist: 'Hoangkid',
        license: 'CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0)',
      }),
    ]);
  });

  it('W07 Lô 16 Media Manifest: findById serves verified Bánh Xèo Bà Dưỡng photo + attribution and empty images for Chợ Hạ Long II', async () => {
    prismaMock.place.findUnique
      .mockResolvedValueOnce({
        id: '62a874a9-13e2-44d2-95b5-30e980b98965',
        name: 'Bánh Xèo Bà Dưỡng',
        nameEn: null,
        description: null,
        address: 'K280/23 Hoàng Diệu, Đà Nẵng',
        latitude: 16.0588,
        longitude: 108.2162,
        priceMin: null,
        priceMax: null,
        openingHours: 'Mo-Su 09:30-21:30',
        images: [],
        coverImage: null,
        rating: null,
        reviewCount: 0,
        deletedAt: null,
        destination: { id: 'dest-dn', name: 'Đà Nẵng', slug: 'da-nang', province: 'Đà Nẵng' },
        category: { id: 'cat-food', name: 'restaurant', icon: 'restaurant', color: '#FF5722' },
        placeSources: [
          {
            id: 'src-bxbd',
            sourceName: 'osm',
            sourceId: 'node/4541527689',
            confidenceScore: 1,
            rawData: { tags: { 'addr:street': 'Hoàng Diệu', opening_hours: 'Mo-Su 09:30-21:30' } },
          },
        ],
        reviews: [],
      })
      .mockResolvedValueOnce({
        id: '6215446b-2fdd-4014-aacf-23de6e45e264',
        name: 'Chợ Hạ Long II',
        nameEn: null,
        description: null,
        address: null,
        latitude: 20.953,
        longitude: 107.078,
        priceMin: null,
        priceMax: null,
        openingHours: null,
        images: [],
        coverImage: null,
        rating: null,
        reviewCount: 0,
        deletedAt: null,
        destination: { id: 'dest-hl', name: 'Hạ Long', slug: 'ha-long', province: 'Quảng Ninh' },
        category: { id: 'cat-market', name: 'shopping', icon: 'store', color: '#795548' },
        placeSources: [
          {
            id: 'src-chl2',
            sourceName: 'osm',
            sourceId: 'way/673558390',
            confidenceScore: 1,
            rawData: { tags: { amenity: 'marketplace' } },
          },
        ],
        reviews: [],
      });

    const bxbd = await placesService.findById('62a874a9-13e2-44d2-95b5-30e980b98965');
    expect(bxbd.images).toEqual([
      'https://thumb.wikimedia.org/wikipedia/commons/thumb/6/64/Banh_xeo_restaurant_%2849373958091%29.jpg/960px-Banh_xeo_restaurant_%2849373958091%29.jpg',
    ]);
    expect(bxbd.coverImage).toBe(bxbd.images[0]);
    expect(bxbd.enrichmentMeta?.imageAttributions).toEqual([
      expect.objectContaining({
        commonsPageUrl:
          'https://commons.wikimedia.org/wiki/File:Banh_xeo_restaurant_(49373958091).jpg',
        artist: 'Martin Lewison from Forest Hills, NY, U.S.A.',
        license: 'CC BY 2.0 (https://creativecommons.org/licenses/by/2.0)',
      }),
    ]);

    const choHaLong2 = await placesService.findById('6215446b-2fdd-4014-aacf-23de6e45e264');
    expect(choHaLong2.images).toEqual([]);
    expect(choHaLong2.coverImage).toBeNull();
    expect(choHaLong2.enrichmentMeta?.imageAttributions).toEqual([]);
  });

  it('W07 Lô 16: findById exposes dual closing-hour sources (21:00 vs 21:30), URLs, and checkedDate 30/11/2026 for Bánh Xèo Bà Dưỡng', async () => {
    prismaMock.place.findUnique.mockResolvedValueOnce({
      id: '62a874a9-13e2-44d2-95b5-30e980b98965',
      name: 'Bánh Xèo Bà Dưỡng',
      nameEn: 'Banh Xeo Ba Duong',
      description: null,
      address: '23 Kiệt 280 Hoàng Diệu',
      latitude: 16.0588034,
      longitude: 108.2160349,
      priceMin: null,
      priceMax: null,
      openingHours: 'Mo-Su 09:30-21:30',
      rating: null,
      reviewCount: 0,
      deletedAt: null,
      destination: { id: 'dest-dn', name: 'Đà Nẵng', slug: 'da-nang', province: 'Đà Nẵng' },
      category: { id: 'cat-food', name: 'restaurant', icon: 'restaurant', color: '#E65100' },
      placeSources: [
        {
          id: 'src-osm-bd',
          sourceName: 'osm',
          sourceId: 'node/4541527689',
          confidenceScore: 1,
          rawData: {
            tags: {
              'addr:housenumber': '23',
              'addr:street': 'Kiệt 280 Hoàng Diệu',
              opening_hours: 'Mo-Su 09:30-21:30',
              phone: '+84 236 3873 168',
            },
          },
        },
      ],
      reviews: [],
    });

    const detail = await placesService.findById('62a874a9-13e2-44d2-95b5-30e980b98965');
    expect(detail.operationalProvenance?.openingHoursStatus).toBe('partial_conflict');
    expect(detail.operationalProvenance?.checkedDate).toBe('2026-11-30');
    expect(detail.operationalProvenance?.checkedDateDisplay).toBe('30/11/2026');
    expect(detail.operationalProvenance?.primarySourceUrl).toBe(
      'https://visitdanang.travel/vi/banh-xeo-ba-duong',
    );
    expect(detail.operationalProvenance?.corroboratingUrls).toContain(
      'https://www.openstreetmap.org/node/4541527689',
    );
    expect(detail.openingHours).toContain('21:00');
    expect(detail.openingHours).toContain('21:30');
    expect(detail.operationalProvenance?.openingHoursNote).toContain('21:00');
    expect(detail.operationalProvenance?.openingHoursNote).toContain('21:30');
    expect(
      detail.operationalProvenance?.missingOrUnverifiedFields.map((f) => f.field),
    ).toContain('closing_time_conflict');
  });

  it('Batch 2 Media Manifest: findById serves verified Trú Vũ Trà Quán photos + attributions and purges disqualified Linh Phong Bảo Tháp images to []', async () => {
    prismaMock.place.findUnique
      .mockResolvedValueOnce({
        id: '8d216c19-e685-4d5e-8bc9-b6d5b396dcc2',
        name: 'Trú Vũ Trà Quán',
        nameEn: null,
        description: null,
        address: 'Trú Vũ Trà Quán, da_nang',
        latitude: 15.9978276,
        longitude: 107.9862426,
        priceMin: null,
        priceMax: null,
        openingHours: null,
        coverImage: null,
        images: [],
        rating: null,
        reviewCount: 0,
        deletedAt: null,
        destination: { id: 'dest-dn', name: 'Đà Nẵng', slug: 'da-nang', province: 'Đà Nẵng' },
        category: { id: 'cat-attr', name: 'attraction', icon: 'place', color: '#1E88E5' },
        placeSources: [
          {
            id: 'src-osm-tv',
            sourceName: 'osm',
            sourceId: 'way/1109970012',
            confidenceScore: 1,
            rawData: { tags: { name: 'Trú Vũ Trà Quán' } },
          },
        ],
        reviews: [],
      })
      .mockResolvedValueOnce({
        id: '85e5b310-bc64-4f1f-a6d2-496af7c482f0',
        name: 'Linh Phong Bảo Tháp',
        nameEn: null,
        description: null,
        address: 'Linh Phong Bảo Tháp, da_nang',
        latitude: 15.9980969,
        longitude: 107.985969,
        priceMin: null,
        priceMax: null,
        openingHours: null,
        coverImage: 'https://upload.wikimedia.org/stale_lizard.jpg',
        images: ['https://upload.wikimedia.org/stale_lizard.jpg'],
        rating: null,
        reviewCount: 0,
        deletedAt: null,
        destination: { id: 'dest-dn', name: 'Đà Nẵng', slug: 'da-nang', province: 'Đà Nẵng' },
        category: { id: 'cat-attr', name: 'attraction', icon: 'place', color: '#1E88E5' },
        placeSources: [
          {
            id: 'src-osm-lpbt',
            sourceName: 'osm',
            sourceId: 'node/13687068650',
            confidenceScore: 1,
            rawData: { tags: { name: 'Linh Phong Bảo Tháp' } },
          },
        ],
        reviews: [],
      });

    const truVu = await placesService.findById('8d216c19-e685-4d5e-8bc9-b6d5b396dcc2');
    expect(truVu.images).toHaveLength(2);
    expect(truVu.coverImage).toBe(truVu.images[0]);
    expect(truVu.enrichmentMeta?.imageAttributions).toEqual(
      expect.arrayContaining([
        expect.objectContaining({
          artist: 'Phương Huy',
          commonsPageUrl:
            'https://commons.wikimedia.org/wiki/File:Tr%C3%BA_V%C5%A9_Tr%C3%A0_qu%C3%A1n_%E1%BB%9F_B%C3%A0_N%C3%A0,_th%C3%A1ng_3_n%C4%83m_2021_(1).jpg',
        }),
      ]),
    );

    const stupa = await placesService.findById('85e5b310-bc64-4f1f-a6d2-496af7c482f0');
    expect(stupa.images).toEqual([]);
    expect(stupa.coverImage).toBeNull();
    expect(stupa.enrichmentMeta?.imageAttributions).toEqual([]);
  });
});
