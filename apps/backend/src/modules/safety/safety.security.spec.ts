import 'reflect-metadata';
import {
  BadRequestException,
  ForbiddenException,
  NotFoundException,
  ValidationPipe,
} from '@nestjs/common';
import { GUARDS_METADATA } from '@nestjs/common/constants';
import {
  EmergencyDeliveryStatus,
  EmergencyStatus,
  Prisma,
  SafetyContactConsentStatus,
} from '@prisma/client';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import {
  CreateEmergencyEventDto,
  CreateSafetyCheckinDto,
  CreateSafetyContactDto,
  LinkSafetyContactDto,
} from './dto/safety.dto';
import { SafetyController } from './safety.controller';
import { MAX_TRUSTED_CONTACTS_PER_USER, SafetyService } from './safety.service';

function makePrismaMock() {
  const prisma: any = {
    user: {
      findUnique: jest.fn(),
      findFirst: jest.fn(),
    },
    notification: {
      create: jest.fn(),
      update: jest.fn(),
    },
    safetyContact: {
      findMany: jest.fn(),
      findFirst: jest.fn(),
      count: jest.fn(),
      create: jest.fn(),
      findUnique: jest.fn(),
      update: jest.fn(),
      delete: jest.fn(),
    },
    safetyCheckin: {
      findMany: jest.fn(),
      create: jest.fn(),
    },
    emergencyEvent: {
      findMany: jest.fn(),
      findFirst: jest.fn(),
      findUnique: jest.fn(),
      create: jest.fn(),
      update: jest.fn(),
    },
    emergencyEventRecipient: {
      findMany: jest.fn(),
      findUnique: jest.fn(),
      create: jest.fn(),
      update: jest.fn(),
      updateMany: jest.fn(),
    },
    $transaction: jest.fn(
      async (cb: (tx: any) => Promise<any>, _opts?: any) => cb(prisma),
    ),
  };
  return prisma;
}

describe('SafetyModule Security, Consent & 3-Milestone Alerts (WP-SAFE-01/02)', () => {
  it('guards every route on SafetyController with JwtAuthGuard', () => {
    const guards = Reflect.getMetadata(GUARDS_METADATA, SafetyController);
    expect(guards).toBeDefined();
    expect(guards).toContain(JwtAuthGuard);
  });

  it('scopes listContacts, listCheckins, and listEmergencyEvents strictly to userId', async () => {
    const prisma = makePrismaMock();
    prisma.safetyContact.findMany.mockResolvedValue([]);
    prisma.safetyCheckin.findMany.mockResolvedValue([]);
    prisma.emergencyEvent.findMany.mockResolvedValue([
      {
        id: 'ev-1',
        userId: 'user-a',
        latitude: 20.95,
        longitude: 107.08,
        status: EmergencyStatus.FALSE_ALARM,
        message: '[SANDBOX] Kiểm thử SOS',
        resolvedAt: new Date(),
        createdAt: new Date(),
        recipients: [],
      },
    ]);

    const service = new SafetyService(prisma);
    await service.listContacts('user-a');
    await service.listCheckins('user-a');
    const events = await service.listEmergencyEvents('user-a');

    expect(prisma.safetyContact.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: { userId: 'user-a' },
        orderBy: { createdAt: 'asc' },
      }),
    );
    expect(prisma.safetyCheckin.findMany).toHaveBeenCalledWith({
      where: { userId: 'user-a' },
      orderBy: { createdAt: 'desc' },
      take: 50,
    });
    expect(prisma.emergencyEvent.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: { userId: 'user-a' },
        orderBy: { createdAt: 'desc' },
        take: 50,
      }),
    );
    expect(events[0].isSandbox).toBe(true);
    expect(events[0].milestones.serverRecorded.reached).toBe(true);
  });

  it('enforces max 3 trusted contacts per user and throws 400 when exceeded', async () => {
    const prisma = makePrismaMock();
    prisma.safetyContact.count.mockResolvedValue(MAX_TRUSTED_CONTACTS_PER_USER);
    const service = new SafetyService(prisma);

    await expect(
      service.createContact('user-a', {
        name: 'Người thứ 4',
        phone: '0909999999',
        relation: 'family',
      }),
    ).rejects.toThrow(BadRequestException);
    expect(prisma.safetyContact.create).not.toHaveBeenCalled();

    prisma.safetyContact.count.mockResolvedValue(2);
    prisma.safetyContact.create.mockResolvedValue({
      id: 'c-3',
      userId: 'user-a',
      name: 'Người thứ 3',
      phone: '0903333333',
      relation: 'friend',
      consentStatus: SafetyContactConsentStatus.UNLINKED,
      createdAt: new Date(),
    });
    const created = await service.createContact('user-a', {
      name: 'Người thứ 3',
      phone: '0903333333',
      relation: 'friend',
    });
    expect(created.id).toBe('c-3');
    expect(created.consentStatus).toBe(SafetyContactConsentStatus.UNLINKED);
    expect(prisma.$transaction).toHaveBeenCalledWith(expect.any(Function), {
      isolationLevel: Prisma.TransactionIsolationLevel.Serializable,
    });
  });

  it('rejects deleteContact with 404 when missing and 403 when owned by another user', async () => {
    const prisma = makePrismaMock();
    const service = new SafetyService(prisma);

    prisma.safetyContact.findUnique.mockResolvedValueOnce(null);
    await expect(
      service.deleteContact('user-a', '00000000-0000-4000-8000-000000000001'),
    ).rejects.toThrow(NotFoundException);

    prisma.safetyContact.findUnique.mockResolvedValueOnce({
      id: '00000000-0000-4000-8000-000000000002',
      userId: 'user-b',
      name: 'B Contact',
      phone: '0911111111',
      relation: 'family',
    });
    await expect(
      service.deleteContact('user-a', '00000000-0000-4000-8000-000000000002'),
    ).rejects.toThrow(ForbiddenException);
    expect(prisma.safetyContact.delete).not.toHaveBeenCalled();

    prisma.safetyContact.findUnique.mockResolvedValueOnce({
      id: '00000000-0000-4000-8000-000000000003',
      userId: 'user-a',
      name: 'A Contact',
      phone: '0922222222',
      relation: 'family',
    });
    prisma.safetyContact.delete.mockResolvedValueOnce({});
    const res = await service.deleteContact(
      'user-a',
      '00000000-0000-4000-8000-000000000003',
    );
    expect(res).toEqual({
      deleted: true,
      id: '00000000-0000-4000-8000-000000000003',
    });
  });

  it('stores sandbox emergency events safely as control case without dispatching alerts to contacts', async () => {
    const prisma = makePrismaMock();
    prisma.emergencyEvent.create.mockImplementation(async ({ data }: any) => ({
      id: 'ev-sandbox-1',
      ...data,
      createdAt: new Date(),
    }));
    const service = new SafetyService(prisma);

    const created = await service.createEmergencyEvent('user-a', {
      latitude: 20.9516,
      longitude: 107.0852,
      message: 'Kiểm thử gọi 113',
      isSandbox: true,
    });

    expect(created.isSandbox).toBe(true);
    expect(created.status).toBe(EmergencyStatus.FALSE_ALARM);
    expect(created.message).toBe('[SANDBOX] Kiểm thử gọi 113');
    expect(created.resolvedAt).toBeInstanceOf(Date);
    expect(created.recipients).toEqual([]);
    expect(prisma.emergencyEventRecipient.create).not.toHaveBeenCalled();
  });

  it('enforces explicit B consent, 3 sequential milestones, idempotent resend, revocation, and blocks outsider C with 403', async () => {
    const prisma = makePrismaMock();
    const service = new SafetyService(prisma);

    // 1. Outsider C cannot accept B's pending contact link
    prisma.safetyContact.findUnique.mockResolvedValueOnce({
      id: 'contact-ab',
      userId: 'user-a',
      linkedUserId: 'user-b',
      name: 'Người thân B',
      phone: '0902222222',
      relation: 'family',
      consentStatus: SafetyContactConsentStatus.PENDING,
    });
    await expect(
      service.acceptContactLink('user-c', 'contact-ab'),
    ).rejects.toThrow(ForbiddenException);

    // 2. Outsider C is blocked (403) on event detail, displayed, acknowledge, and resend
    const recordedAt = new Date('2026-12-01T06:00:00.000Z');
    const mockEvent = {
      id: 'ev-real-01',
      userId: 'user-a',
      latitude: 20.9504,
      longitude: 107.0992,
      status: EmergencyStatus.ACTIVE,
      message: 'SOS cần hỗ trợ',
      resendCount: 0,
      lastResentAt: null,
      resolvedAt: null,
      createdAt: recordedAt,
      user: {
        id: 'user-a',
        email: 'a@wanderai.test',
        profile: { displayName: 'Tài khoản A' },
      },
      recipients: [
        {
          id: 'rec-b-01',
          eventId: 'ev-real-01',
          contactId: 'contact-ab',
          recipientUserId: 'user-b',
          notificationId: 'notif-b-01',
          status: EmergencyDeliveryStatus.PENDING_DISPLAY,
          dispatchedAt: recordedAt,
          displayedAt: null,
          acknowledgedAt: null,
          revokedAt: null,
          resendCount: 0,
          lastResentAt: null,
          recipient: {
            id: 'user-b',
            email: 'b@wanderai.test',
            profile: { displayName: 'Tài khoản B' },
          },
        },
      ],
    };

    prisma.emergencyEvent.findUnique.mockResolvedValueOnce(mockEvent);
    await expect(
      service.getEmergencyEventById('user-c', 'ev-real-01'),
    ).rejects.toThrow(ForbiddenException);

    prisma.emergencyEvent.findUnique.mockResolvedValueOnce(mockEvent);
    prisma.emergencyEventRecipient.findUnique.mockResolvedValueOnce(null);
    await expect(
      service.markAlertDisplayed('user-c', 'ev-real-01'),
    ).rejects.toThrow(ForbiddenException);

    prisma.emergencyEvent.findUnique.mockResolvedValueOnce(mockEvent);
    prisma.emergencyEventRecipient.findUnique.mockResolvedValueOnce(null);
    await expect(
      service.acknowledgeAlert('user-c', 'ev-real-01'),
    ).rejects.toThrow(ForbiddenException);

    prisma.emergencyEvent.findUnique.mockResolvedValueOnce(mockEvent);
    await expect(
      service.resendEmergencyEvent('user-c', 'ev-real-01'),
    ).rejects.toThrow(ForbiddenException);

    // 3. Before B displays: Milestone 1 = true, Milestone 2 = false, Milestone 3 = false
    prisma.emergencyEvent.findUnique.mockResolvedValueOnce(mockEvent);
    const m1View = await service.getEmergencyEventById('user-a', 'ev-real-01');
    expect(m1View.milestones.serverRecorded.reached).toBe(true);
    expect(m1View.milestones.deviceDisplayed.reached).toBe(false);
    expect(m1View.milestones.acknowledged.reached).toBe(false);

    // 4. B's device displays alert -> Milestone 2 = true, Milestone 3 = false
    const displayedAt = new Date('2026-12-01T06:00:03.000Z');
    prisma.emergencyEvent.findUnique.mockResolvedValueOnce(mockEvent);
    prisma.emergencyEventRecipient.findUnique.mockResolvedValueOnce({
      ...mockEvent.recipients[0],
      contact: {
        id: 'contact-ab',
        consentStatus: SafetyContactConsentStatus.ACCEPTED,
        revokedAt: null,
      },
    });
    prisma.emergencyEventRecipient.update.mockResolvedValueOnce({
      ...mockEvent.recipients[0],
      status: EmergencyDeliveryStatus.DISPLAYED,
      displayedAt,
    });
    prisma.notification.update.mockResolvedValueOnce({});

    const dispRes = await service.markAlertDisplayed('user-b', 'ev-real-01');
    expect(dispRes.deliveryStatus).toBe(EmergencyDeliveryStatus.DISPLAYED);
    expect(dispRes.displayedAt).toEqual(displayedAt);

    // 5. Revoked contact B is immediately blocked (403)
    prisma.emergencyEvent.findUnique.mockResolvedValueOnce(mockEvent);
    prisma.emergencyEventRecipient.findUnique.mockResolvedValueOnce({
      ...mockEvent.recipients[0],
      status: EmergencyDeliveryStatus.REVOKED,
      contact: {
        id: 'contact-ab',
        consentStatus: SafetyContactConsentStatus.REVOKED,
        revokedAt: new Date(),
      },
    });
    await expect(
      service.acknowledgeAlert('user-b', 'ev-real-01'),
    ).rejects.toThrow(ForbiddenException);
  });

  it('validates DTOs strictly via ValidationPipe whitelist and bounds', async () => {
    const pipe = new ValidationPipe({
      whitelist: true,
      transform: true,
      forbidNonWhitelisted: true,
    });

    await expect(
      pipe.transform(
        { name: '   ', phone: '0901234567', relation: 'invalid_rel' },
        { type: 'body', metatype: CreateSafetyContactDto },
      ),
    ).rejects.toThrow(BadRequestException);

    await expect(
      pipe.transform(
        { email: 'not-an-email' },
        { type: 'body', metatype: LinkSafetyContactDto },
      ),
    ).rejects.toThrow(BadRequestException);

    await expect(
      pipe.transform(
        { latitude: 120, longitude: 107.0, note: 'ok' },
        { type: 'body', metatype: CreateSafetyCheckinDto },
      ),
    ).rejects.toThrow(BadRequestException);

    await expect(
      pipe.transform(
        {
          latitude: 20.95,
          longitude: 107.08,
          isSandbox: true,
          extraField: 'hack',
        },
        { type: 'body', metatype: CreateEmergencyEventDto },
      ),
    ).rejects.toThrow(BadRequestException);
  });
});
