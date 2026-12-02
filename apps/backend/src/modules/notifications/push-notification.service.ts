import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../../prisma/prisma.service';
import { RegisterPushDeviceDto } from './dto/push-device.dto';

export type PushProviderDispatchStatus =
  | 'NOT_ATTEMPTED'
  | 'NO_ACTIVE_DEVICE'
  | 'PROVIDER_CONFIG_MISSING'
  | 'PROVIDER_ACCEPTED_PENDING_DISPLAY'
  | 'PROVIDER_FAILED';

export interface EmergencyPushPayload {
  eventId: string;
  senderId: string;
  senderDisplayName: string;
  latitude: number;
  longitude: number;
  message: string | null;
}

export interface EmergencyPushDispatchResult {
  providerStatus: PushProviderDispatchStatus;
  targetDeviceCount: number;
  acceptedAt: Date | null;
  messageId: string | null;
}

@Injectable()
export class PushNotificationService {
  private readonly logger = new Logger(PushNotificationService.name);

  constructor(private readonly prisma: PrismaService) {}

  private maskToken(token: string): string {
    if (!token || token.length <= 14) return '***';
    return `${token.slice(0, 8)}...${token.slice(-6)}`;
  }

  async registerDevice(userId: string, dto: RegisterPushDeviceDto) {
    const platform = dto.platform ?? 'android';
    const now = new Date();

    const saved = await this.prisma.$transaction(async (tx) => {
      // Sever any prior active binding of this physical deviceId or pushToken on another account
      await tx.pushDevice.updateMany({
        where: {
          userId: { not: userId },
          isActive: true,
          OR: [{ deviceId: dto.deviceId }, { pushToken: dto.pushToken }],
        },
        data: {
          isActive: false,
          unboundAt: now,
          unbindReason: 'ACCOUNT_SWITCH',
        },
      });

      return tx.pushDevice.upsert({
        where: {
          userId_deviceId: {
            userId,
            deviceId: dto.deviceId,
          },
        },
        create: {
          userId,
          deviceId: dto.deviceId,
          pushToken: dto.pushToken,
          platform,
          isActive: true,
          boundAt: now,
          unboundAt: null,
          unbindReason: null,
        },
        update: {
          pushToken: dto.pushToken,
          platform,
          isActive: true,
          boundAt: now,
          unboundAt: null,
          unbindReason: null,
        },
      });
    });

    this.logger.log(
      `[PUSH_DEVICE_BOUND] ${JSON.stringify({
        userId,
        deviceId: saved.deviceId,
        platform: saved.platform,
        maskedToken: this.maskToken(saved.pushToken),
      })}`,
    );

    return {
      id: saved.id,
      userId: saved.userId,
      deviceId: saved.deviceId,
      platform: saved.platform,
      maskedToken: this.maskToken(saved.pushToken),
      isActive: saved.isActive,
      boundAt: saved.boundAt,
    };
  }

  async unbindDevice(
    userId: string,
    deviceId: string,
    reason = 'LOGOUT',
  ): Promise<{ unboundCount: number; deviceId: string }> {
    const now = new Date();
    const res = await this.prisma.pushDevice.updateMany({
      where: {
        userId,
        deviceId: deviceId.trim(),
        isActive: true,
      },
      data: {
        isActive: false,
        unboundAt: now,
        unbindReason: reason,
      },
    });

    this.logger.log(
      `[PUSH_DEVICE_UNBOUND] ${JSON.stringify({
        userId,
        deviceId: deviceId.trim(),
        reason,
        unboundCount: res.count,
      })}`,
    );

    return { unboundCount: res.count, deviceId: deviceId.trim() };
  }

  async unbindAllForUser(
    userId: string,
    reason = 'LOGOUT',
  ): Promise<{ unboundCount: number }> {
    const now = new Date();
    const res = await this.prisma.pushDevice.updateMany({
      where: { userId, isActive: true },
      data: {
        isActive: false,
        unboundAt: now,
        unbindReason: reason,
      },
    });
    return { unboundCount: res.count };
  }

  async listActiveDevices(userId: string) {
    const rows = await this.prisma.pushDevice.findMany({
      where: { userId, isActive: true },
      orderBy: { updatedAt: 'desc' },
    });
    return rows.map((r) => ({
      id: r.id,
      userId: r.userId,
      deviceId: r.deviceId,
      platform: r.platform,
      maskedToken: this.maskToken(r.pushToken),
      isActive: r.isActive,
      boundAt: r.boundAt,
      updatedAt: r.updatedAt,
    }));
  }

  async dispatchEmergencyPush(
    recipientUserId: string,
    payload: EmergencyPushPayload,
  ): Promise<EmergencyPushDispatchResult> {
    if (!this.prisma?.pushDevice?.findMany) {
      return {
        providerStatus: 'NOT_ATTEMPTED',
        targetDeviceCount: 0,
        acceptedAt: null,
        messageId: null,
      };
    }

    const activeDevices = await this.prisma.pushDevice.findMany({
      where: { userId: recipientUserId, isActive: true },
      orderBy: { updatedAt: 'desc' },
    });

    if (activeDevices.length === 0) {
      return {
        providerStatus: 'NO_ACTIVE_DEVICE',
        targetDeviceCount: 0,
        acceptedAt: null,
        messageId: null,
      };
    }

    const tokens = activeDevices.map((d) => d.pushToken);
    const webhookUrl = process.env.FCM_PUSH_WEBHOOK_URL?.trim();
    const fcmServerKey = process.env.FCM_LEGACY_SERVER_KEY?.trim();

    if (!webhookUrl && !fcmServerKey) {
      return {
        providerStatus: 'PROVIDER_CONFIG_MISSING',
        targetDeviceCount: tokens.length,
        acceptedAt: null,
        messageId: null,
      };
    }

    const title = `Cảnh báo SOS khẩn cấp từ ${payload.senderDisplayName}`;
    const coordText = `${payload.latitude.toFixed(6)}, ${payload.longitude.toFixed(6)}`;
    const body = payload.message
      ? `${payload.message} · Vị trí: ${coordText}`
      : `Tín hiệu SOS tại tọa độ ${coordText}. Chạm để mở và xác nhận.`;

    try {
      const targetEndpoint =
        webhookUrl || 'https://fcm.googleapis.com/fcm/send';
      const headers: Record<string, string> = {
        'Content-Type': 'application/json',
      };
      if (!webhookUrl && fcmServerKey) {
        headers['Authorization'] = `key=${fcmServerKey}`;
      } else if (process.env.FCM_PUSH_WEBHOOK_SECRET?.trim()) {
        headers['X-Push-Gateway-Secret'] =
          process.env.FCM_PUSH_WEBHOOK_SECRET.trim();
      }

      const requestBody = webhookUrl
        ? {
            recipientUserId,
            tokens,
            priority: 'high',
            channelId: 'gomate_sos_critical',
            notification: { title, body },
            data: {
              kind: 'EMERGENCY_EVENT_ALERT',
              eventId: payload.eventId,
              senderId: payload.senderId,
              senderDisplayName: payload.senderDisplayName,
              latitude: String(payload.latitude),
              longitude: String(payload.longitude),
              message: payload.message ?? '',
            },
          }
        : {
            registration_ids: tokens,
            priority: 'high',
            notification: {
              title,
              body,
              android_channel_id: 'gomate_sos_critical',
            },
            data: {
              kind: 'EMERGENCY_EVENT_ALERT',
              eventId: payload.eventId,
              senderId: payload.senderId,
              senderDisplayName: payload.senderDisplayName,
            },
          };

      const resp = await fetch(targetEndpoint, {
        method: 'POST',
        headers,
        body: JSON.stringify(requestBody),
        signal: AbortSignal.timeout(8_000),
      });

      if (!resp.ok) {
        this.logger.warn(
          `[SOS_PUSH_PROVIDER_HTTP_ERROR] status=${resp.status} eventId=${payload.eventId} recipientUserId=${recipientUserId}`,
        );
        return {
          providerStatus: 'PROVIDER_FAILED',
          targetDeviceCount: tokens.length,
          acceptedAt: null,
          messageId: null,
        };
      }

      let messageId = `push-${payload.eventId.slice(0, 8)}-${Date.now()}`;
      try {
        const parsed = (await resp.json()) as Record<string, unknown>;
        if (typeof parsed.messageId === 'string' && parsed.messageId.trim()) {
          messageId = parsed.messageId.trim();
        } else if (
          typeof parsed.multicast_id === 'number' ||
          typeof parsed.multicast_id === 'string'
        ) {
          messageId = String(parsed.multicast_id);
        }
      } catch {
        // Keep generated fallback messageId if 2xx body is empty
      }

      const acceptedAt = new Date();
      this.logger.log(
        `[SOS_PUSH_PROVIDER_ACCEPTED] ${JSON.stringify({
          eventId: payload.eventId,
          recipientUserId,
          targetDeviceCount: tokens.length,
          messageId,
          note: 'Provider accepted request; status remains PENDING_DISPLAY until Device B confirms display.',
        })}`,
      );

      return {
        providerStatus: 'PROVIDER_ACCEPTED_PENDING_DISPLAY',
        targetDeviceCount: tokens.length,
        acceptedAt,
        messageId,
      };
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      this.logger.warn(
        `[SOS_PUSH_PROVIDER_EXCEPTION] eventId=${payload.eventId} recipientUserId=${recipientUserId} err=${msg}`,
      );
      return {
        providerStatus: 'PROVIDER_FAILED',
        targetDeviceCount: tokens.length,
        acceptedAt: null,
        messageId: null,
      };
    }
  }
}
