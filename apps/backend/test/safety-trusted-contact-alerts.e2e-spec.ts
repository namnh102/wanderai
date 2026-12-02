import { INestApplication, ValidationPipe } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { Test, TestingModule } from '@nestjs/testing';
import * as bcrypt from 'bcryptjs';
import * as request from 'supertest';
import { AppModule } from '../src/app.module';
import { HttpExceptionFilter } from '../src/common/filters/http-exception.filter';
import { TransformInterceptor } from '../src/common/interceptors/transform.interceptor';
import { PrismaService } from '../src/prisma/prisma.service';

describe('Safety Trusted Contact Consent & 3-Milestone Alerts (e2e)', () => {
  let app: INestApplication;
  let prisma: PrismaService;
  let jwtService: JwtService;

  let userAId: string;
  let userBId: string;
  let userCId: string;
  let tokenA: string;
  let tokenB: string;
  let tokenC: string;

  const runId = Date.now();
  const emailA = `safety_a_${runId}@wanderai.test`;
  const emailB = `safety_b_${runId}@wanderai.test`;
  const emailC = `safety_c_${runId}@wanderai.test`;

  beforeAll(async () => {
    const moduleFixture: TestingModule = await Test.createTestingModule({
      imports: [AppModule],
    }).compile();

    app = moduleFixture.createNestApplication();
    app.useGlobalPipes(
      new ValidationPipe({
        whitelist: true,
        transform: true,
        forbidNonWhitelisted: true,
      }),
    );
    app.useGlobalFilters(new HttpExceptionFilter());
    app.useGlobalInterceptors(new TransformInterceptor());
    await app.init();

    prisma = app.get(PrismaService);
    jwtService = app.get(JwtService);

    const hash = await bcrypt.hash('TestPass123!', 10);
    const uA = await prisma.user.create({
      data: {
        email: emailA,
        passwordHash: hash,
        profile: { create: { displayName: 'Du khách A' } },
      },
    });
    const uB = await prisma.user.create({
      data: {
        email: emailB,
        passwordHash: hash,
        profile: { create: { displayName: 'Liên hệ tin cậy B' } },
      },
    });
    const uC = await prisma.user.create({
      data: {
        email: emailC,
        passwordHash: hash,
        profile: { create: { displayName: 'Người ngoài danh sách C' } },
      },
    });

    userAId = uA.id;
    userBId = uB.id;
    userCId = uC.id;

    tokenA = jwtService.sign({ sub: uA.id, email: uA.email });
    tokenB = jwtService.sign({ sub: uB.id, email: uB.email });
    tokenC = jwtService.sign({ sub: uC.id, email: uC.email });
  });

  afterAll(async () => {
    const userIds = [userAId, userBId, userCId].filter(Boolean);
    if (userIds.length > 0) {
      await prisma.emergencyEventRecipient.deleteMany({
        where: { recipientUserId: { in: userIds } },
      });
      await prisma.emergencyEvent.deleteMany({
        where: { userId: { in: userIds } },
      });
      await prisma.safetyContact.deleteMany({
        where: { userId: { in: userIds } },
      });
      await prisma.notification.deleteMany({
        where: { userId: { in: userIds } },
      });
      await prisma.profile.deleteMany({
        where: { userId: { in: userIds } },
      });
      await prisma.user.deleteMany({
        where: { id: { in: userIds } },
      });
    }
    await app.close();
  });

  it('verifies consent linking, pending non-delivery, Sandbox control, 3 sequential milestones, idempotent resend, outsider C blocking, and link revocation', async () => {
    // 1. A adds B with linkedEmail -> status starts as PENDING (not ACCEPTED yet)
    const createContactRes = await request(app.getHttpServer())
      .post('/safety/contacts')
      .set('Authorization', `Bearer ${tokenA}`)
      .send({
        name: 'Liên hệ tin cậy B',
        phone: '0902345678',
        relation: 'family',
        linkedEmail: emailB,
      })
      .expect(201);

    const contactId = createContactRes.body.data.id as string;
    expect(createContactRes.body.data.consentStatus).toBe('PENDING');
    expect(createContactRes.body.data.linkedUser.id).toBe(userBId);

    // While PENDING, A triggers an SOS -> B MUST NOT receive alert before consenting!
    const preConsentSos = await request(app.getHttpServer())
      .post('/safety/emergency-events')
      .set('Authorization', `Bearer ${tokenA}`)
      .send({
        latitude: 20.9504,
        longitude: 107.0992,
        message: 'SOS khi B chưa đồng ý',
        isSandbox: false,
      })
      .expect(201);
    expect(preConsentSos.body.data.recipients).toHaveLength(0);

    const alertsBeforeConsent = await request(app.getHttpServer())
      .get('/safety/alerts')
      .set('Authorization', `Bearer ${tokenB}`)
      .expect(200);
    expect(alertsBeforeConsent.body.data).toHaveLength(0);

    // Outsider C cannot accept B's consent request (403)
    await request(app.getHttpServer())
      .post(`/safety/contacts/${contactId}/accept`)
      .set('Authorization', `Bearer ${tokenC}`)
      .expect(403);

    // 2. B inspects incoming-links and accepts consent
    const incomingRes = await request(app.getHttpServer())
      .get('/safety/incoming-links')
      .set('Authorization', `Bearer ${tokenB}`)
      .expect(200);
    expect(incomingRes.body.data).toHaveLength(1);
    expect(incomingRes.body.data[0].consentStatus).toBe('PENDING');

    const acceptRes = await request(app.getHttpServer())
      .post(`/safety/contacts/${contactId}/accept`)
      .set('Authorization', `Bearer ${tokenB}`)
      .expect(200);
    expect(acceptRes.body.data.consentStatus).toBe('ACCEPTED');

    // 3. Sandbox control case: even after B accepted, Sandbox SOS stays isolated and does NOT alert B
    const sandboxRes = await request(app.getHttpServer())
      .post('/safety/emergency-events')
      .set('Authorization', `Bearer ${tokenA}`)
      .send({
        latitude: 20.9504,
        longitude: 107.0992,
        message: 'Kiểm thử Sandbox đối chứng',
        isSandbox: true,
      })
      .expect(201);
    expect(sandboxRes.body.data.isSandbox).toBe(true);
    expect(sandboxRes.body.data.status).toBe('FALSE_ALARM');
    expect(sandboxRes.body.data.recipients).toHaveLength(0);

    const bAlertsAfterSandbox = await request(app.getHttpServer())
      .get('/safety/alerts')
      .set('Authorization', `Bearer ${tokenB}`)
      .expect(200);
    expect(bAlertsAfterSandbox.body.data).toHaveLength(0);

    // 4. Real SOS Event — Milestone 1: Server records event (M2=false, M3=false)
    const clientKey = `sos-e2e-${runId}`;
    const sosRes = await request(app.getHttpServer())
      .post('/safety/emergency-events')
      .set('Authorization', `Bearer ${tokenA}`)
      .send({
        latitude: 20.950412,
        longitude: 107.099231,
        message: 'Cần hỗ trợ tại Bảo tàng Quảng Ninh',
        isSandbox: false,
        clientRequestId: clientKey,
      })
      .expect(201);

    const eventId = sosRes.body.data.id as string;
    expect(sosRes.body.data.milestones.serverRecorded.reached).toBe(true);
    expect(sosRes.body.data.milestones.deviceDisplayed.reached).toBe(false);
    expect(sosRes.body.data.milestones.acknowledged.reached).toBe(false);
    expect(sosRes.body.data.recipients).toHaveLength(1);
    expect(sosRes.body.data.recipients[0].recipientUserId).toBe(userBId);
    expect(sosRes.body.data.recipients[0].status).toBe('PENDING_DISPLAY');

    // Outsider C is completely isolated & blocked (403 on GET/displayed/acknowledge/resend, [] on alerts)
    const cAlerts = await request(app.getHttpServer())
      .get('/safety/alerts')
      .set('Authorization', `Bearer ${tokenC}`)
      .expect(200);
    expect(cAlerts.body.data).toHaveLength(0);

    await request(app.getHttpServer())
      .get(`/safety/emergency-events/${eventId}`)
      .set('Authorization', `Bearer ${tokenC}`)
      .expect(403);
    await request(app.getHttpServer())
      .post(`/safety/emergency-events/${eventId}/displayed`)
      .set('Authorization', `Bearer ${tokenC}`)
      .expect(403);
    await request(app.getHttpServer())
      .post(`/safety/emergency-events/${eventId}/acknowledge`)
      .set('Authorization', `Bearer ${tokenC}`)
      .expect(403);
    await request(app.getHttpServer())
      .post(`/safety/emergency-events/${eventId}/resend`)
      .set('Authorization', `Bearer ${tokenC}`)
      .expect(403);

    // 5. Milestone 2: Device B fetches & displays alert -> M2=true, M3=false
    const bAlerts = await request(app.getHttpServer())
      .get('/safety/alerts')
      .set('Authorization', `Bearer ${tokenB}`)
      .expect(200);
    expect(bAlerts.body.data).toHaveLength(1);
    expect(bAlerts.body.data[0].eventId).toBe(eventId);

    await request(app.getHttpServer())
      .post(`/safety/emergency-events/${eventId}/displayed`)
      .set('Authorization', `Bearer ${tokenB}`)
      .expect(200);

    const aAfterM2 = await request(app.getHttpServer())
      .get(`/safety/emergency-events/${eventId}`)
      .set('Authorization', `Bearer ${tokenA}`)
      .expect(200);
    expect(aAfterM2.body.data.milestones.serverRecorded.reached).toBe(true);
    expect(aAfterM2.body.data.milestones.deviceDisplayed.reached).toBe(true);
    expect(aAfterM2.body.data.milestones.acknowledged.reached).toBe(false);

    // 6. Resend / retry same event (both clientRequestId duplicate AND explicit /resend)
    const dupCreateRes = await request(app.getHttpServer())
      .post('/safety/emergency-events')
      .set('Authorization', `Bearer ${tokenA}`)
      .send({
        latitude: 20.950412,
        longitude: 107.099231,
        message: 'Cần hỗ trợ tại Bảo tàng Quảng Ninh',
        isSandbox: false,
        clientRequestId: clientKey,
      })
      .expect(201);
    expect(dupCreateRes.body.data.id).toBe(eventId);
    expect(dupCreateRes.body.data.idempotentDuplicate).toBe(true);

    const resendRes = await request(app.getHttpServer())
      .post(`/safety/emergency-events/${eventId}/resend`)
      .set('Authorization', `Bearer ${tokenA}`)
      .expect(200);
    expect(resendRes.body.data.id).toBe(eventId);
    expect(resendRes.body.data.idempotentResend).toBe(true);
    expect(resendRes.body.data.resendCount).toBe(1);
    // Preserves Milestone 2 without duplicating alert rows for B!
    expect(resendRes.body.data.milestones.deviceDisplayed.reached).toBe(true);
    const bAlertsAfterResend = await request(app.getHttpServer())
      .get('/safety/alerts')
      .set('Authorization', `Bearer ${tokenB}`)
      .expect(200);
    expect(bAlertsAfterResend.body.data).toHaveLength(1);
    expect(bAlertsAfterResend.body.data[0].resendCount).toBe(1);

    // 7. Milestone 3: B taps Acknowledge -> M1=true, M2=true, M3=true on A
    await request(app.getHttpServer())
      .post(`/safety/emergency-events/${eventId}/acknowledge`)
      .set('Authorization', `Bearer ${tokenB}`)
      .expect(200);

    const aAfterM3 = await request(app.getHttpServer())
      .get(`/safety/emergency-events/${eventId}`)
      .set('Authorization', `Bearer ${tokenA}`)
      .expect(200);
    expect(aAfterM3.body.data.milestones.serverRecorded.reached).toBe(true);
    expect(aAfterM3.body.data.milestones.deviceDisplayed.reached).toBe(true);
    expect(aAfterM3.body.data.milestones.acknowledged.reached).toBe(true);

    // 8. Revoke link: A revokes B -> new SOS event does NOT deliver to B and B gets 403 on new event
    const revokeRes = await request(app.getHttpServer())
      .post(`/safety/contacts/${contactId}/revoke`)
      .set('Authorization', `Bearer ${tokenA}`)
      .expect(200);
    expect(revokeRes.body.data.consentStatus).toBe('REVOKED');

    const postRevokeSos = await request(app.getHttpServer())
      .post('/safety/emergency-events')
      .set('Authorization', `Bearer ${tokenA}`)
      .send({
        latitude: 20.955,
        longitude: 107.08,
        message: 'SOS sau khi thu hồi liên kết',
        isSandbox: false,
      })
      .expect(201);
    const postRevokeEventId = postRevokeSos.body.data.id as string;
    expect(postRevokeSos.body.data.recipients).toHaveLength(0);

    await request(app.getHttpServer())
      .get(`/safety/emergency-events/${postRevokeEventId}`)
      .set('Authorization', `Bearer ${tokenB}`)
      .expect(403);
    await request(app.getHttpServer())
      .post(`/safety/emergency-events/${postRevokeEventId}/displayed`)
      .set('Authorization', `Bearer ${tokenB}`)
      .expect(403);
    await request(app.getHttpServer())
      .post(`/safety/emergency-events/${postRevokeEventId}/acknowledge`)
      .set('Authorization', `Bearer ${tokenB}`)
      .expect(403);
  });
});
