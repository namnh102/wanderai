import {
  BadRequestException,
  ForbiddenException,
  Injectable,
  Logger,
  NotFoundException,
  Optional,
} from '@nestjs/common';
import {
  EmergencyDeliveryStatus,
  EmergencyStatus,
  NotificationType,
  Prisma,
  SafetyContactConsentStatus,
} from '@prisma/client';
import { PrismaService } from '../../prisma/prisma.service';
import { PushNotificationService } from '../notifications/push-notification.service';
import {
  CreateEmergencyEventDto,
  CreateSafetyCheckinDto,
  CreateSafetyContactDto,
  LinkSafetyContactDto,
} from './dto/safety.dto';

export const MAX_TRUSTED_CONTACTS_PER_USER = 3;

interface UserSummary {
  id: string;
  email: string;
  profile?: { displayName: string | null } | null;
}

@Injectable()
export class SafetyService {
  private readonly logger = new Logger(SafetyService.name);

  constructor(
    private readonly prisma: PrismaService,
    @Optional() private readonly pushService?: PushNotificationService,
  ) {}

  private displayNameOf(user?: UserSummary | null): string {
    const raw = user?.profile?.displayName?.trim();
    if (raw && raw.length > 0) return raw;
    const emailPrefix = user?.email?.split('@')[0]?.trim();
    return emailPrefix && emailPrefix.length > 0
      ? emailPrefix
      : 'Người dùng GoMate';
  }

  private emitTrace(payload: Record<string, unknown>): void {
    this.logger.log(
      `[SAFETY_TRACE] ${JSON.stringify({
        ts: new Date().toISOString(),
        ...payload,
      })}`,
    );
  }

  private isSandboxMessage(message?: string | null): boolean {
    return typeof message === 'string' && message.startsWith('[SANDBOX]');
  }

  private formatContactView(row: {
    id: string;
    userId: string;
    name: string;
    phone: string;
    relation: string;
    linkedUserId?: string | null;
    consentStatus?: SafetyContactConsentStatus;
    notificationId?: string | null;
    invitedAt?: Date | null;
    respondedAt?: Date | null;
    revokedAt?: Date | null;
    createdAt: Date;
    updatedAt?: Date;
    linkedUser?: UserSummary | null;
  }) {
    const consentStatus =
      row.consentStatus ?? SafetyContactConsentStatus.UNLINKED;
    return {
      id: row.id,
      userId: row.userId,
      name: row.name,
      phone: row.phone,
      relation: row.relation,
      linkedUserId: row.linkedUserId ?? null,
      consentStatus,
      notificationId: row.notificationId ?? null,
      invitedAt: row.invitedAt ?? null,
      respondedAt: row.respondedAt ?? null,
      revokedAt: row.revokedAt ?? null,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt ?? row.createdAt,
      linkedUser: row.linkedUser
        ? {
            id: row.linkedUser.id,
            email: row.linkedUser.email,
            displayName: this.displayNameOf(row.linkedUser),
          }
        : null,
    };
  }

  private formatEmergencyEventView(
    row: {
      id: string;
      userId: string;
      clientRequestId?: string | null;
      latitude: number;
      longitude: number;
      status: EmergencyStatus;
      message: string | null;
      resendCount?: number;
      lastResentAt?: Date | null;
      resolvedAt: Date | null;
      createdAt: Date;
      recipients?: Array<{
        id: string;
        eventId: string;
        contactId: string | null;
        recipientUserId: string;
        status: EmergencyDeliveryStatus;
        dispatchedAt: Date;
        pushProviderStatus?: string;
        pushProviderAcceptedAt?: Date | null;
        pushProviderMessageId?: string | null;
        pushTargetDeviceCount?: number;
        displayedAt: Date | null;
        acknowledgedAt: Date | null;
        revokedAt: Date | null;
        resendCount: number;
        lastResentAt: Date | null;
        recipient?: UserSummary | null;
      }>;
    },
    extra?: { idempotentDuplicate?: boolean; idempotentResend?: boolean },
  ) {
    const isSandbox = this.isSandboxMessage(row.message);
    const allRecipients = row.recipients ?? [];
    const activeRecipients = allRecipients.filter(
      (r) => r.status !== EmergencyDeliveryStatus.REVOKED,
    );

    const displayedDates = activeRecipients
      .filter((r) => r.displayedAt != null)
      .map((r) => r.displayedAt as Date)
      .sort((a, b) => a.getTime() - b.getTime());

    const acknowledgedDates = activeRecipients
      .filter((r) => r.acknowledgedAt != null)
      .map((r) => r.acknowledgedAt as Date)
      .sort((a, b) => a.getTime() - b.getTime());

    const pushAcceptedDates = activeRecipients
      .filter((r) => r.pushProviderAcceptedAt != null)
      .map((r) => r.pushProviderAcceptedAt as Date)
      .sort((a, b) => a.getTime() - b.getTime());

    const recipientsView = allRecipients.map((r) => ({
      id: r.id,
      contactId: r.contactId,
      recipientUserId: r.recipientUserId,
      recipientEmail: r.recipient?.email ?? null,
      recipientDisplayName: r.recipient
        ? this.displayNameOf(r.recipient)
        : 'Liên hệ tin cậy',
      status: r.status,
      dispatchedAt: r.dispatchedAt,
      pushProviderStatus: r.pushProviderStatus ?? 'NOT_ATTEMPTED',
      pushProviderAcceptedAt: r.pushProviderAcceptedAt ?? null,
      pushTargetDeviceCount: r.pushTargetDeviceCount ?? 0,
      displayedAt: r.displayedAt,
      acknowledgedAt: r.acknowledgedAt,
      revokedAt: r.revokedAt,
      resendCount: r.resendCount,
      lastResentAt: r.lastResentAt,
    }));

    const isWaitingForDeviceDisplay =
      !isSandbox &&
      activeRecipients.length > 0 &&
      displayedDates.length === 0 &&
      acknowledgedDates.length === 0;

    const senderWaitingNoticeVi = isWaitingForDeviceDisplay
      ? pushAcceptedDates.length > 0
        ? 'Nhà cung cấp thông báo đẩy đã nhận lệnh gửi, nhưng chưa có xác nhận hiển thị từ thiết bị người tin cậy (đang chờ).'
        : 'Máy chủ đã ghi nhận SOS, đang chờ thiết bị người tin cậy hiển thị cảnh báo.'
      : null;

    return {
      id: row.id,
      eventId: row.id,
      userId: row.userId,
      clientRequestId: row.clientRequestId ?? null,
      latitude: row.latitude,
      longitude: row.longitude,
      status: row.status,
      message: row.message,
      isSandbox,
      resendCount: row.resendCount ?? 0,
      lastResentAt: row.lastResentAt ?? null,
      resolvedAt: row.resolvedAt,
      createdAt: row.createdAt,
      isWaitingForDeviceDisplay,
      senderWaitingNoticeVi,
      milestones: {
        serverRecorded: {
          reached: true,
          at: row.createdAt,
        },
        pushDispatched: {
          reached: pushAcceptedDates.length > 0,
          at: pushAcceptedDates[0] ?? null,
          acceptedCount: pushAcceptedDates.length,
          totalRecipients: activeRecipients.length,
        },
        deviceDisplayed: {
          reached: displayedDates.length > 0,
          at: displayedDates[0] ?? null,
          count: displayedDates.length,
          totalRecipients: activeRecipients.length,
        },
        acknowledged: {
          reached: acknowledgedDates.length > 0,
          at: acknowledgedDates[0] ?? null,
          count: acknowledgedDates.length,
          totalRecipients: activeRecipients.length,
        },
      },
      recipients: recipientsView,
      ...(extra?.idempotentDuplicate !== undefined
        ? { idempotentDuplicate: extra.idempotentDuplicate }
        : {}),
      ...(extra?.idempotentResend !== undefined
        ? { idempotentResend: extra.idempotentResend }
        : {}),
    };
  }

  async listContacts(userId: string) {
    const rows = await this.prisma.safetyContact.findMany({
      where: { userId },
      orderBy: { createdAt: 'asc' },
      include: {
        linkedUser: {
          select: {
            id: true,
            email: true,
            profile: { select: { displayName: true } },
          },
        },
      },
    });
    return rows.map((row) => this.formatContactView(row));
  }

  async listIncomingLinks(userId: string) {
    const rows = await this.prisma.safetyContact.findMany({
      where: {
        linkedUserId: userId,
        consentStatus: { not: SafetyContactConsentStatus.UNLINKED },
      },
      orderBy: { updatedAt: 'desc' },
      include: {
        user: {
          select: {
            id: true,
            email: true,
            profile: { select: { displayName: true } },
          },
        },
      },
    });

    return rows.map((row) => ({
      contactId: row.id,
      ownerId: row.userId,
      ownerEmail: row.user?.email ?? '',
      ownerDisplayName: this.displayNameOf(row.user),
      contactName: row.name,
      phone: row.phone,
      relation: row.relation,
      consentStatus: row.consentStatus,
      invitedAt: row.invitedAt ?? row.createdAt,
      respondedAt: row.respondedAt ?? null,
      revokedAt: row.revokedAt ?? null,
    }));
  }

  async createContact(userId: string, dto: CreateSafetyContactDto) {
    const normalizedEmail = dto.linkedEmail?.trim().toLowerCase();

    const created = await this.prisma.$transaction(
      async (tx) => {
        const existingCount = await tx.safetyContact.count({
          where: { userId },
        });
        if (existingCount >= MAX_TRUSTED_CONTACTS_PER_USER) {
          throw new BadRequestException(
            `Tối đa ${MAX_TRUSTED_CONTACTS_PER_USER} người liên hệ tin cậy cho mỗi tài khoản.`,
          );
        }

        if (!normalizedEmail) {
          return tx.safetyContact.create({
            data: {
              userId,
              name: dto.name,
              phone: dto.phone,
              relation: dto.relation,
            },
          });
        }

        const [owner, targetUser] = await Promise.all([
          tx.user.findUnique({
            where: { id: userId },
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          }),
          tx.user.findFirst({
            where: { email: normalizedEmail, deletedAt: null },
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          }),
        ]);

        if (!targetUser) {
          throw new NotFoundException(
            'Không tìm thấy tài khoản GoMate với email này.',
          );
        }
        if (targetUser.id === userId) {
          throw new BadRequestException(
            'Không thể tự liên kết tài khoản của chính bạn làm liên hệ tin cậy.',
          );
        }

        const duplicateLink = await tx.safetyContact.findFirst({
          where: {
            userId,
            linkedUserId: targetUser.id,
            consentStatus: {
              in: [
                SafetyContactConsentStatus.PENDING,
                SafetyContactConsentStatus.ACCEPTED,
              ],
            },
          },
        });
        if (duplicateLink) {
          throw new BadRequestException(
            'Tài khoản này đã có trong danh sách liên hệ tin cậy của bạn.',
          );
        }

        const now = new Date();
        const contact = await tx.safetyContact.create({
          data: {
            userId,
            name: dto.name,
            phone: dto.phone,
            relation: dto.relation,
            linkedUserId: targetUser.id,
            consentStatus: SafetyContactConsentStatus.PENDING,
            invitedAt: now,
          },
        });

        const ownerName = this.displayNameOf(owner);
        const notif = await tx.notification.create({
          data: {
            userId: targetUser.id,
            type: NotificationType.SAFETY_ALERT,
            title: `${ownerName} mời bạn làm liên hệ tin cậy`,
            body: `Đồng ý để nhận cảnh báo an toàn / SOS từ ${ownerName} (${owner?.email ?? ''}).`,
            data: {
              kind: 'SAFETY_CONTACT_CONSENT',
              contactId: contact.id,
              ownerId: userId,
              ownerDisplayName: ownerName,
              ownerEmail: owner?.email ?? '',
              relation: dto.relation,
              status: SafetyContactConsentStatus.PENDING,
            },
          },
        });

        const updatedContact = await tx.safetyContact.update({
          where: { id: contact.id },
          data: { notificationId: notif.id },
          include: {
            linkedUser: {
              select: {
                id: true,
                email: true,
                profile: { select: { displayName: true } },
              },
            },
          },
        });

        this.emitTrace({
          action: 'CONTACT_LINK_REQUESTED',
          contactId: updatedContact.id,
          ownerId: userId,
          linkedUserId: targetUser.id,
          consentStatus: SafetyContactConsentStatus.PENDING,
        });

        return updatedContact;
      },
      { isolationLevel: Prisma.TransactionIsolationLevel.Serializable },
    );

    return this.formatContactView(created);
  }

  async linkContactAccount(
    userId: string,
    contactId: string,
    dto: LinkSafetyContactDto,
  ) {
    const normalizedEmail = dto.email.trim().toLowerCase();

    const updated = await this.prisma.$transaction(async (tx) => {
      const contact = await tx.safetyContact.findUnique({
        where: { id: contactId },
        include: {
          linkedUser: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
        },
      });
      if (!contact) {
        throw new NotFoundException('Không tìm thấy người liên hệ tin cậy.');
      }
      if (contact.userId !== userId) {
        throw new ForbiddenException(
          'Bạn không có quyền chỉnh sửa người liên hệ của tài khoản khác.',
        );
      }

      const [owner, targetUser] = await Promise.all([
        tx.user.findUnique({
          where: { id: userId },
          select: {
            id: true,
            email: true,
            profile: { select: { displayName: true } },
          },
        }),
        tx.user.findFirst({
          where: { email: normalizedEmail, deletedAt: null },
          select: {
            id: true,
            email: true,
            profile: { select: { displayName: true } },
          },
        }),
      ]);

      if (!targetUser) {
        throw new NotFoundException(
          'Không tìm thấy tài khoản GoMate với email này.',
        );
      }
      if (targetUser.id === userId) {
        throw new BadRequestException(
          'Không thể tự liên kết tài khoản của chính bạn làm liên hệ tin cậy.',
        );
      }

      // Idempotent if already PENDING or ACCEPTED for the exact same user on this contact
      if (
        contact.linkedUserId === targetUser.id &&
        (contact.consentStatus === SafetyContactConsentStatus.PENDING ||
          contact.consentStatus === SafetyContactConsentStatus.ACCEPTED)
      ) {
        return contact;
      }

      const duplicateOther = await tx.safetyContact.findFirst({
        where: {
          userId,
          id: { not: contactId },
          linkedUserId: targetUser.id,
          consentStatus: {
            in: [
              SafetyContactConsentStatus.PENDING,
              SafetyContactConsentStatus.ACCEPTED,
            ],
          },
        },
      });
      if (duplicateOther) {
        throw new BadRequestException(
          'Tài khoản này đã được liên kết ở một mục liên hệ tin cậy khác.',
        );
      }

      const now = new Date();
      const ownerName = this.displayNameOf(owner);
      const notif = await tx.notification.create({
        data: {
          userId: targetUser.id,
          type: NotificationType.SAFETY_ALERT,
          title: `${ownerName} mời bạn làm liên hệ tin cậy`,
          body: `Đồng ý để nhận cảnh báo an toàn / SOS từ ${ownerName} (${owner?.email ?? ''}).`,
          data: {
            kind: 'SAFETY_CONTACT_CONSENT',
            contactId: contact.id,
            ownerId: userId,
            ownerDisplayName: ownerName,
            ownerEmail: owner?.email ?? '',
            relation: contact.relation,
            status: SafetyContactConsentStatus.PENDING,
          },
        },
      });

      const saved = await tx.safetyContact.update({
        where: { id: contactId },
        data: {
          linkedUserId: targetUser.id,
          consentStatus: SafetyContactConsentStatus.PENDING,
          notificationId: notif.id,
          invitedAt: now,
          respondedAt: null,
          revokedAt: null,
        },
        include: {
          linkedUser: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
        },
      });

      this.emitTrace({
        action: 'CONTACT_LINK_REQUESTED',
        contactId: saved.id,
        ownerId: userId,
        linkedUserId: targetUser.id,
        consentStatus: SafetyContactConsentStatus.PENDING,
      });

      return saved;
    });

    return this.formatContactView(updated);
  }

  async acceptContactLink(userId: string, contactId: string) {
    const updated = await this.prisma.$transaction(async (tx) => {
      const contact = await tx.safetyContact.findUnique({
        where: { id: contactId },
        include: {
          user: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
          linkedUser: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
        },
      });

      if (!contact) {
        throw new NotFoundException('Không tìm thấy yêu cầu liên kết tin cậy.');
      }
      if (!contact.linkedUserId || contact.linkedUserId !== userId) {
        throw new ForbiddenException(
          'Bạn không có quyền xác nhận yêu cầu liên kết của tài khoản khác.',
        );
      }
      if (contact.consentStatus === SafetyContactConsentStatus.REVOKED) {
        throw new BadRequestException(
          'Yêu cầu liên kết tin cậy này đã bị thu hồi.',
        );
      }
      if (contact.consentStatus === SafetyContactConsentStatus.ACCEPTED) {
        return contact;
      }

      const now = new Date();
      const saved = await tx.safetyContact.update({
        where: { id: contactId },
        data: {
          consentStatus: SafetyContactConsentStatus.ACCEPTED,
          respondedAt: now,
          revokedAt: null,
        },
        include: {
          user: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
          linkedUser: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
        },
      });

      if (contact.notificationId) {
        await tx.notification.update({
          where: { id: contact.notificationId },
          data: {
            isRead: true,
            data: {
              kind: 'SAFETY_CONTACT_CONSENT',
              contactId: contact.id,
              ownerId: contact.userId,
              ownerDisplayName: this.displayNameOf(contact.user),
              ownerEmail: contact.user?.email ?? '',
              relation: contact.relation,
              status: SafetyContactConsentStatus.ACCEPTED,
              respondedAt: now.toISOString(),
            },
          },
        });
      }

      const linkedName = this.displayNameOf(saved.linkedUser);
      await tx.notification.create({
        data: {
          userId: contact.userId,
          type: NotificationType.SAFETY_ALERT,
          title: `${linkedName} đã đồng ý nhận cảnh báo an toàn`,
          body: `${linkedName} (${saved.linkedUser?.email ?? ''}) đã xác nhận làm liên hệ tin cậy của bạn.`,
          data: {
            kind: 'SAFETY_CONTACT_CONSENT_ACCEPTED',
            contactId: contact.id,
            linkedUserId: userId,
            linkedDisplayName: linkedName,
            status: SafetyContactConsentStatus.ACCEPTED,
          },
        },
      });

      this.emitTrace({
        action: 'CONTACT_LINK_ACCEPTED',
        contactId: saved.id,
        ownerId: saved.userId,
        linkedUserId: userId,
        consentStatus: SafetyContactConsentStatus.ACCEPTED,
      });

      return saved;
    });

    return this.formatContactView(updated);
  }

  async declineContactLink(userId: string, contactId: string) {
    const updated = await this.prisma.$transaction(async (tx) => {
      const contact = await tx.safetyContact.findUnique({
        where: { id: contactId },
        include: {
          user: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
          linkedUser: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
        },
      });

      if (!contact) {
        throw new NotFoundException('Không tìm thấy yêu cầu liên kết tin cậy.');
      }
      if (!contact.linkedUserId || contact.linkedUserId !== userId) {
        throw new ForbiddenException(
          'Bạn không có quyền từ chối yêu cầu liên kết của tài khoản khác.',
        );
      }
      if (contact.consentStatus === SafetyContactConsentStatus.REVOKED) {
        throw new BadRequestException(
          'Yêu cầu liên kết tin cậy này đã bị thu hồi.',
        );
      }
      if (contact.consentStatus === SafetyContactConsentStatus.DECLINED) {
        return contact;
      }

      const now = new Date();
      const saved = await tx.safetyContact.update({
        where: { id: contactId },
        data: {
          consentStatus: SafetyContactConsentStatus.DECLINED,
          respondedAt: now,
        },
        include: {
          linkedUser: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
        },
      });

      if (contact.notificationId) {
        await tx.notification.update({
          where: { id: contact.notificationId },
          data: {
            isRead: true,
            data: {
              kind: 'SAFETY_CONTACT_CONSENT',
              contactId: contact.id,
              ownerId: contact.userId,
              ownerDisplayName: this.displayNameOf(contact.user),
              ownerEmail: contact.user?.email ?? '',
              relation: contact.relation,
              status: SafetyContactConsentStatus.DECLINED,
              respondedAt: now.toISOString(),
            },
          },
        });
      }

      this.emitTrace({
        action: 'CONTACT_LINK_DECLINED',
        contactId: saved.id,
        ownerId: saved.userId,
        linkedUserId: userId,
        consentStatus: SafetyContactConsentStatus.DECLINED,
      });

      return saved;
    });

    return this.formatContactView(updated);
  }

  async revokeContactLink(userId: string, contactId: string) {
    const updated = await this.prisma.$transaction(async (tx) => {
      const contact = await tx.safetyContact.findUnique({
        where: { id: contactId },
        include: {
          user: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
          linkedUser: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
        },
      });

      if (!contact) {
        throw new NotFoundException('Không tìm thấy người liên hệ tin cậy.');
      }
      const isOwner = contact.userId === userId;
      const isLinkedRecipient =
        contact.linkedUserId != null && contact.linkedUserId === userId;
      if (!isOwner && !isLinkedRecipient) {
        throw new ForbiddenException(
          'Bạn không có quyền thu hồi liên kết của tài khoản khác.',
        );
      }

      const now = new Date();
      const saved = await tx.safetyContact.update({
        where: { id: contactId },
        data: {
          consentStatus: SafetyContactConsentStatus.REVOKED,
          revokedAt: now,
        },
        include: {
          linkedUser: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
        },
      });

      if (contact.notificationId) {
        await tx.notification.update({
          where: { id: contact.notificationId },
          data: {
            data: {
              kind: 'SAFETY_CONTACT_CONSENT',
              contactId: contact.id,
              ownerId: contact.userId,
              ownerDisplayName: this.displayNameOf(contact.user),
              ownerEmail: contact.user?.email ?? '',
              relation: contact.relation,
              status: SafetyContactConsentStatus.REVOKED,
              revokedAt: now.toISOString(),
            },
          },
        });
      }

      // Immediately revoke any unacknowledged alert deliveries tied to this contact
      if (contact.linkedUserId) {
        await tx.emergencyEventRecipient.updateMany({
          where: {
            contactId: contact.id,
            recipientUserId: contact.linkedUserId,
            status: { not: EmergencyDeliveryStatus.ACKNOWLEDGED },
          },
          data: {
            status: EmergencyDeliveryStatus.REVOKED,
            revokedAt: now,
          },
        });
      }

      this.emitTrace({
        action: 'CONTACT_LINK_REVOKED',
        contactId: saved.id,
        revokedByUserId: userId,
        ownerId: saved.userId,
        linkedUserId: saved.linkedUserId,
        consentStatus: SafetyContactConsentStatus.REVOKED,
      });

      return saved;
    });

    return this.formatContactView(updated);
  }

  async deleteContact(userId: string, contactId: string) {
    const contact = await this.prisma.safetyContact.findUnique({
      where: { id: contactId },
    });
    if (!contact) {
      throw new NotFoundException('Không tìm thấy người liên hệ tin cậy.');
    }
    if (contact.userId !== userId) {
      throw new ForbiddenException(
        'Bạn không có quyền xóa người liên hệ của tài khoản khác.',
      );
    }

    if (this.prisma.emergencyEventRecipient?.updateMany && contact.linkedUserId) {
      await this.prisma.emergencyEventRecipient.updateMany({
        where: {
          contactId: contact.id,
          recipientUserId: contact.linkedUserId,
          status: { not: EmergencyDeliveryStatus.ACKNOWLEDGED },
        },
        data: {
          status: EmergencyDeliveryStatus.REVOKED,
          revokedAt: new Date(),
        },
      });
    }

    await this.prisma.safetyContact.delete({
      where: { id: contactId },
    });

    return { deleted: true, id: contactId };
  }

  async listCheckins(userId: string) {
    return this.prisma.safetyCheckin.findMany({
      where: { userId },
      orderBy: { createdAt: 'desc' },
      take: 50,
    });
  }

  async createCheckin(userId: string, dto: CreateSafetyCheckinDto) {
    return this.prisma.safetyCheckin.create({
      data: {
        userId,
        latitude: dto.latitude,
        longitude: dto.longitude,
        note: dto.note ?? null,
      },
    });
  }

  private get eventInclude() {
    return {
      recipients: {
        orderBy: { createdAt: 'asc' as const },
        include: {
          recipient: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
        },
      },
    };
  }

  async listEmergencyEvents(userId: string) {
    const rows = await this.prisma.emergencyEvent.findMany({
      where: { userId },
      orderBy: { createdAt: 'desc' },
      take: 50,
      include: this.eventInclude,
    });

    return rows.map((row) => this.formatEmergencyEventView(row));
  }

  async getEmergencyEventById(userId: string, eventId: string) {
    const event = await this.prisma.emergencyEvent.findUnique({
      where: { id: eventId },
      include: {
        user: {
          select: {
            id: true,
            email: true,
            profile: { select: { displayName: true } },
          },
        },
        ...this.eventInclude,
      },
    });

    if (!event) {
      throw new NotFoundException('Không tìm thấy sự kiện khẩn cấp.');
    }

    const isOwner = event.userId === userId;
    if (!isOwner) {
      const recipientRow = (event.recipients ?? []).find(
        (r) =>
          r.recipientUserId === userId &&
          r.status !== EmergencyDeliveryStatus.REVOKED,
      );
      if (!recipientRow) {
        this.emitTrace({
          action: 'EVENT_ACCESS_DENIED',
          eventId,
          actorId: userId,
          reason: 'NOT_OWNER_OR_ACTIVE_RECIPIENT',
        });
        throw new ForbiddenException(
          'Bạn không nằm trong danh sách liên hệ tin cậy được phép xem sự kiện này.',
        );
      }

      if (recipientRow.contactId) {
        const contact = await this.prisma.safetyContact.findUnique({
          where: { id: recipientRow.contactId },
        });
        if (
          !contact ||
          contact.consentStatus !== SafetyContactConsentStatus.ACCEPTED ||
          contact.revokedAt != null
        ) {
          this.emitTrace({
            action: 'EVENT_ACCESS_DENIED',
            eventId,
            actorId: userId,
            reason: 'CONTACT_LINK_REVOKED_OR_INACTIVE',
          });
          throw new ForbiddenException(
            'Liên kết tin cậy của bạn đã bị thu hồi hoặc chưa được xác nhận.',
          );
        }
      }
    }

    return {
      ...this.formatEmergencyEventView(event),
      senderDisplayName: event.user
        ? this.displayNameOf(event.user)
        : 'Người dùng GoMate',
      senderEmail: event.user?.email ?? null,
    };
  }

  async createEmergencyEvent(userId: string, dto: CreateEmergencyEventDto) {
    const isSandbox = dto.isSandbox === true;
    const cleanClientRequestId = dto.clientRequestId?.trim() || undefined;

    if (cleanClientRequestId && this.prisma.emergencyEvent.findFirst) {
      const existing = await this.prisma.emergencyEvent.findFirst({
        where: { userId, clientRequestId: cleanClientRequestId },
        include: this.eventInclude,
      });
      if (existing) {
        this.emitTrace({
          action: 'EVENT_CREATE_IDEMPOTENT_HIT',
          eventId: existing.id,
          ownerId: userId,
          clientRequestId: cleanClientRequestId,
          isSandbox: this.isSandboxMessage(existing.message),
        });
        return this.formatEmergencyEventView(existing, {
          idempotentDuplicate: true,
        });
      }
    }

    const rawMessage = dto.message?.trim();
    const storedMessage = isSandbox
      ? rawMessage && rawMessage.length > 0
        ? rawMessage.startsWith('[SANDBOX]')
          ? rawMessage
          : `[SANDBOX] ${rawMessage}`
        : '[SANDBOX] Kiểm thử an toàn'
      : rawMessage && rawMessage.length > 0
        ? rawMessage
        : null;

    const status =
      dto.status ??
      (isSandbox ? EmergencyStatus.FALSE_ALARM : EmergencyStatus.ACTIVE);

    // Control path: Sandbox mode preserves exact existing behavior and never dispatches real SOS alerts.
    if (isSandbox) {
      const createdSandbox = await this.prisma.emergencyEvent.create({
        data: {
          userId,
          ...(cleanClientRequestId
            ? { clientRequestId: cleanClientRequestId }
            : {}),
          latitude: dto.latitude,
          longitude: dto.longitude,
          status,
          message: storedMessage,
          resolvedAt: new Date(),
        },
      });

      this.emitTrace({
        action: 'EVENT_CREATED_SANDBOX',
        milestone: 'M1_SERVER_RECORDED_SANDBOX',
        eventId: createdSandbox.id,
        ownerId: userId,
        isSandbox: true,
        dispatchedRecipients: 0,
      });

      return this.formatEmergencyEventView({
        ...createdSandbox,
        recipients: [],
      });
    }

    const createdReal = await this.prisma.$transaction(async (tx) => {
      if (cleanClientRequestId && tx.emergencyEvent.findFirst) {
        const dup = await tx.emergencyEvent.findFirst({
          where: { userId, clientRequestId: cleanClientRequestId },
          include: this.eventInclude,
        });
        if (dup) {
          return { event: dup, duplicate: true };
        }
      }

      const sender = tx.user?.findUnique
        ? await tx.user.findUnique({
            where: { id: userId },
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          })
        : null;

      const acceptedContacts = tx.safetyContact?.findMany
        ? await tx.safetyContact.findMany({
            where: {
              userId,
              consentStatus: SafetyContactConsentStatus.ACCEPTED,
              linkedUserId: { not: null },
              revokedAt: null,
            },
            orderBy: { createdAt: 'asc' },
          })
        : [];

      const event = await tx.emergencyEvent.create({
        data: {
          userId,
          ...(cleanClientRequestId
            ? { clientRequestId: cleanClientRequestId }
            : {}),
          latitude: dto.latitude,
          longitude: dto.longitude,
          status,
          message: storedMessage,
          resolvedAt: null,
        },
      });

      const senderName = this.displayNameOf(sender);
      const coordText = `${dto.latitude.toFixed(6)}, ${dto.longitude.toFixed(6)}`;

      for (const contact of acceptedContacts) {
        if (!contact.linkedUserId) continue;

        const notif = await tx.notification.create({
          data: {
            userId: contact.linkedUserId,
            type: NotificationType.SAFETY_ALERT,
            title: `Cảnh báo SOS khẩn cấp từ ${senderName}`,
            body: storedMessage
              ? `${storedMessage} · Vị trí: ${coordText}`
              : `Tín hiệu SOS tại tọa độ ${coordText}. Vui lòng kiểm tra và xác nhận đã xem.`,
            data: {
              kind: 'EMERGENCY_EVENT_ALERT',
              eventId: event.id,
              senderId: userId,
              senderDisplayName: senderName,
              senderEmail: sender?.email ?? '',
              latitude: dto.latitude,
              longitude: dto.longitude,
              message: storedMessage,
              status: EmergencyDeliveryStatus.PENDING_DISPLAY,
            },
          },
        });

        await tx.emergencyEventRecipient.create({
          data: {
            eventId: event.id,
            contactId: contact.id,
            recipientUserId: contact.linkedUserId,
            notificationId: notif.id,
            status: EmergencyDeliveryStatus.PENDING_DISPLAY,
            dispatchedAt: new Date(),
          },
        });
      }

      const hydrated = tx.emergencyEvent.findUnique
        ? await tx.emergencyEvent.findUnique({
            where: { id: event.id },
            include: this.eventInclude,
          })
        : { ...event, recipients: [] };

      return { event: hydrated ?? { ...event, recipients: [] }, duplicate: false };
    });

    let finalEvent = createdReal.event;
    if (!createdReal.duplicate) {
      finalEvent = await this.dispatchPushToActiveRecipients(
        userId,
        createdReal.event,
      );
      this.emitTrace({
        action: 'EVENT_CREATED',
        milestone: 'M1_SERVER_RECORDED',
        eventId: finalEvent.id,
        ownerId: userId,
        isSandbox: false,
        recipientUserIds: (finalEvent.recipients ?? []).map(
          (r) => r.recipientUserId,
        ),
      });
    }

    return this.formatEmergencyEventView(finalEvent, {
      ...(createdReal.duplicate ? { idempotentDuplicate: true } : {}),
    });
  }

  private async dispatchPushToActiveRecipients(
    senderId: string,
    event: any,
  ): Promise<any> {
    if (!this.pushService || !Array.isArray(event?.recipients) || event.recipients.length === 0) {
      return event;
    }

    const sender = this.prisma.user?.findUnique
      ? await this.prisma.user.findUnique({
          where: { id: senderId },
          select: {
            id: true,
            email: true,
            profile: { select: { displayName: true } },
          },
        })
      : null;
    const senderDisplayName = this.displayNameOf(sender);

    let anyUpdated = false;
    for (const rec of event.recipients) {
      if (
        rec.status === EmergencyDeliveryStatus.REVOKED ||
        rec.status === EmergencyDeliveryStatus.ACKNOWLEDGED
      ) {
        continue;
      }
      const pushRes = await this.pushService.dispatchEmergencyPush(
        rec.recipientUserId,
        {
          eventId: event.id,
          senderId,
          senderDisplayName,
          latitude: event.latitude,
          longitude: event.longitude,
          message: event.message ?? null,
        },
      );
      if (this.prisma.emergencyEventRecipient?.update) {
        await this.prisma.emergencyEventRecipient.update({
          where: { id: rec.id },
          data: {
            pushProviderStatus: pushRes.providerStatus,
            pushProviderAcceptedAt: pushRes.acceptedAt,
            pushProviderMessageId: pushRes.messageId,
            pushTargetDeviceCount: pushRes.targetDeviceCount,
            // Critically: keep status = PENDING_DISPLAY (displayedAt untouched) until Device B confirms!
          },
        });
        anyUpdated = true;
      }
    }

    if (anyUpdated && this.prisma.emergencyEvent?.findUnique) {
      const refreshed = await this.prisma.emergencyEvent.findUnique({
        where: { id: event.id },
        include: this.eventInclude,
      });
      if (refreshed) return refreshed;
    }
    return event;
  }

  async resendEmergencyEvent(userId: string, eventId: string) {
    const result = await this.prisma.$transaction(async (tx) => {
      const event = await tx.emergencyEvent.findUnique({
        where: { id: eventId },
        include: this.eventInclude,
      });
      if (!event) {
        throw new NotFoundException('Không tìm thấy sự kiện khẩn cấp.');
      }
      if (event.userId !== userId) {
        this.emitTrace({
          action: 'EVENT_RESEND_DENIED',
          eventId,
          actorId: userId,
        });
        throw new ForbiddenException(
          'Chỉ chủ tài khoản phát cảnh báo mới được gửi lại sự kiện này.',
        );
      }
      if (this.isSandboxMessage(event.message)) {
        throw new BadRequestException(
          'Sự kiện kiểm thử (Sandbox) không gửi cảnh báo tới người liên hệ.',
        );
      }

      const now = new Date();
      const sender = await tx.user.findUnique({
        where: { id: userId },
        select: {
          id: true,
          email: true,
          profile: { select: { displayName: true } },
        },
      });
      const senderName = this.displayNameOf(sender);
      const coordText = `${event.latitude.toFixed(6)}, ${event.longitude.toFixed(6)}`;

      // Sync with currently ACCEPTED contacts: never resend to REVOKED contacts,
      // and never create duplicate EmergencyEvent or duplicate Notification rows!
      const acceptedContacts = await tx.safetyContact.findMany({
        where: {
          userId,
          consentStatus: SafetyContactConsentStatus.ACCEPTED,
          linkedUserId: { not: null },
          revokedAt: null,
        },
      });
      const acceptedByUserId = new Map(
        acceptedContacts
          .filter((c) => c.linkedUserId != null)
          .map((c) => [c.linkedUserId as string, c]),
      );

      for (const existingRec of event.recipients ?? []) {
        const activeContact = acceptedByUserId.get(existingRec.recipientUserId);
        if (
          !activeContact ||
          existingRec.status === EmergencyDeliveryStatus.REVOKED
        ) {
          continue;
        }

        await tx.emergencyEventRecipient.update({
          where: { id: existingRec.id },
          data: {
            resendCount: { increment: 1 },
            lastResentAt: now,
          },
        });

        // If recipient has NOT acknowledged yet, bump existing notification to unread without duplicating it
        if (
          existingRec.notificationId &&
          existingRec.status !== EmergencyDeliveryStatus.ACKNOWLEDGED
        ) {
          await tx.notification.update({
            where: { id: existingRec.notificationId },
            data: {
              isRead: false,
              data: {
                kind: 'EMERGENCY_EVENT_ALERT',
                eventId: event.id,
                senderId: userId,
                senderDisplayName: senderName,
                senderEmail: sender?.email ?? '',
                latitude: event.latitude,
                longitude: event.longitude,
                message: event.message,
                status: existingRec.status,
                resendCount: existingRec.resendCount + 1,
                lastResentAt: now.toISOString(),
              },
            },
          });
        }
        acceptedByUserId.delete(existingRec.recipientUserId);
      }

      // If a newly accepted contact was added after initial trigger, attach once for this same eventId
      for (const [linkedUserId, contact] of acceptedByUserId.entries()) {
        const notif = await tx.notification.create({
          data: {
            userId: linkedUserId,
            type: NotificationType.SAFETY_ALERT,
            title: `Cảnh báo SOS khẩn cấp từ ${senderName}`,
            body: event.message
              ? `${event.message} · Vị trí: ${coordText}`
              : `Tín hiệu SOS tại tọa độ ${coordText}. Vui lòng kiểm tra và xác nhận đã xem.`,
            data: {
              kind: 'EMERGENCY_EVENT_ALERT',
              eventId: event.id,
              senderId: userId,
              senderDisplayName: senderName,
              senderEmail: sender?.email ?? '',
              latitude: event.latitude,
              longitude: event.longitude,
              message: event.message,
              status: EmergencyDeliveryStatus.PENDING_DISPLAY,
              resendCount: 1,
              lastResentAt: now.toISOString(),
            },
          },
        });
        await tx.emergencyEventRecipient.create({
          data: {
            eventId: event.id,
            contactId: contact.id,
            recipientUserId: linkedUserId,
            notificationId: notif.id,
            status: EmergencyDeliveryStatus.PENDING_DISPLAY,
            dispatchedAt: now,
            resendCount: 1,
            lastResentAt: now,
          },
        });
      }

      await tx.emergencyEvent.update({
        where: { id: eventId },
        data: {
          resendCount: { increment: 1 },
          lastResentAt: now,
        },
      });

      const updated = await tx.emergencyEvent.findUnique({
        where: { id: eventId },
        include: this.eventInclude,
      });

      this.emitTrace({
        action: 'EVENT_RESENT',
        eventId,
        ownerId: userId,
        resendCount: updated?.resendCount ?? event.resendCount + 1,
      });

      return updated!;
    });

    const finalResent = await this.dispatchPushToActiveRecipients(
      userId,
      result,
    );
    return this.formatEmergencyEventView(finalResent, { idempotentResend: true });
  }

  async listIncomingAlerts(userId: string) {
    const rows = await this.prisma.emergencyEventRecipient.findMany({
      where: {
        recipientUserId: userId,
        status: { not: EmergencyDeliveryStatus.REVOKED },
      },
      orderBy: { createdAt: 'desc' },
      take: 30,
      include: {
        contact: true,
        event: {
          include: {
            user: {
              select: {
                id: true,
                email: true,
                profile: { select: { displayName: true } },
              },
            },
          },
        },
      },
    });

    return rows
      .filter((row) => {
        if (!row.event) return false;
        if (this.isSandboxMessage(row.event.message)) return false;
        if (
          row.contact &&
          (row.contact.consentStatus !== SafetyContactConsentStatus.ACCEPTED ||
            row.contact.revokedAt != null)
        ) {
          return false;
        }
        return true;
      })
      .map((row) => ({
        deliveryId: row.id,
        eventId: row.eventId,
        senderId: row.event.userId,
        senderEmail: row.event.user?.email ?? '',
        senderDisplayName: this.displayNameOf(row.event.user),
        latitude: row.event.latitude,
        longitude: row.event.longitude,
        message: row.event.message,
        eventStatus: row.event.status,
        deliveryStatus: row.status,
        recordedAt: row.event.createdAt,
        dispatchedAt: row.dispatchedAt,
        displayedAt: row.displayedAt,
        acknowledgedAt: row.acknowledgedAt,
        resendCount: row.resendCount,
        lastResentAt: row.lastResentAt,
      }));
  }

  private async verifyActiveRecipientAccess(
    tx: Prisma.TransactionClient,
    userId: string,
    eventId: string,
    attemptedAction: string,
  ) {
    const event = await tx.emergencyEvent.findUnique({
      where: { id: eventId },
      include: {
        user: {
          select: {
            id: true,
            email: true,
            profile: { select: { displayName: true } },
          },
        },
      },
    });
    if (!event) {
      throw new NotFoundException('Không tìm thấy sự kiện cảnh báo.');
    }

    const recipient = await tx.emergencyEventRecipient.findUnique({
      where: {
        eventId_recipientUserId: {
          eventId,
          recipientUserId: userId,
        },
      },
      include: { contact: true },
    });

    if (!recipient) {
      this.emitTrace({
        action: `${attemptedAction}_DENIED`,
        eventId,
        actorId: userId,
        reason: 'NOT_IN_TRUSTED_RECIPIENTS',
      });
      throw new ForbiddenException(
        'Tài khoản của bạn không nằm trong danh sách liên hệ tin cậy của sự kiện này.',
      );
    }

    if (
      recipient.status === EmergencyDeliveryStatus.REVOKED ||
      (recipient.contact &&
        (recipient.contact.consentStatus !==
          SafetyContactConsentStatus.ACCEPTED ||
          recipient.contact.revokedAt != null))
    ) {
      this.emitTrace({
        action: `${attemptedAction}_DENIED`,
        eventId,
        actorId: userId,
        reason: 'TRUSTED_LINK_REVOKED',
      });
      throw new ForbiddenException(
        'Liên kết tin cậy đã bị thu hồi nên bạn không thể thao tác trên sự kiện này.',
      );
    }

    return { event, recipient };
  }

  async markAlertDisplayed(userId: string, eventId: string) {
    return this.prisma.$transaction(async (tx) => {
      const { event, recipient } = await this.verifyActiveRecipientAccess(
        tx,
        userId,
        eventId,
        'ALERT_DISPLAYED',
      );

      if (recipient.displayedAt != null) {
        return {
          eventId,
          recipientUserId: userId,
          deliveryStatus: recipient.status,
          displayedAt: recipient.displayedAt,
          acknowledgedAt: recipient.acknowledgedAt,
          idempotent: true,
        };
      }

      const now = new Date();
      const nextStatus =
        recipient.status === EmergencyDeliveryStatus.ACKNOWLEDGED
          ? EmergencyDeliveryStatus.ACKNOWLEDGED
          : EmergencyDeliveryStatus.DISPLAYED;

      const updated = await tx.emergencyEventRecipient.update({
        where: { id: recipient.id },
        data: {
          displayedAt: now,
          status: nextStatus,
        },
      });

      if (recipient.notificationId) {
        const senderName = this.displayNameOf(event.user);
        await tx.notification.update({
          where: { id: recipient.notificationId },
          data: {
            data: {
              kind: 'EMERGENCY_EVENT_ALERT',
              eventId: event.id,
              senderId: event.userId,
              senderDisplayName: senderName,
              senderEmail: event.user?.email ?? '',
              latitude: event.latitude,
              longitude: event.longitude,
              message: event.message,
              status: nextStatus,
              displayedAt: now.toISOString(),
            },
          },
        });
      }

      this.emitTrace({
        action: 'ALERT_DISPLAYED',
        milestone: 'M2_DEVICE_B_DISPLAYED',
        eventId,
        ownerId: event.userId,
        recipientUserId: userId,
        displayedAt: now.toISOString(),
      });

      return {
        eventId,
        recipientUserId: userId,
        deliveryStatus: updated.status,
        displayedAt: updated.displayedAt,
        acknowledgedAt: updated.acknowledgedAt,
        idempotent: false,
      };
    });
  }

  async acknowledgeAlert(userId: string, eventId: string) {
    return this.prisma.$transaction(async (tx) => {
      const { event, recipient } = await this.verifyActiveRecipientAccess(
        tx,
        userId,
        eventId,
        'ALERT_ACKNOWLEDGED',
      );

      if (recipient.acknowledgedAt != null) {
        return {
          eventId,
          recipientUserId: userId,
          deliveryStatus: recipient.status,
          displayedAt: recipient.displayedAt,
          acknowledgedAt: recipient.acknowledgedAt,
          idempotent: true,
        };
      }

      const now = new Date();
      const effectiveDisplayedAt = recipient.displayedAt ?? now;
      const updated = await tx.emergencyEventRecipient.update({
        where: { id: recipient.id },
        data: {
          displayedAt: effectiveDisplayedAt,
          acknowledgedAt: now,
          status: EmergencyDeliveryStatus.ACKNOWLEDGED,
        },
        include: {
          recipient: {
            select: {
              id: true,
              email: true,
              profile: { select: { displayName: true } },
            },
          },
        },
      });

      if (recipient.notificationId) {
        const senderName = this.displayNameOf(event.user);
        await tx.notification.update({
          where: { id: recipient.notificationId },
          data: {
            isRead: true,
            data: {
              kind: 'EMERGENCY_EVENT_ALERT',
              eventId: event.id,
              senderId: event.userId,
              senderDisplayName: senderName,
              senderEmail: event.user?.email ?? '',
              latitude: event.latitude,
              longitude: event.longitude,
              message: event.message,
              status: EmergencyDeliveryStatus.ACKNOWLEDGED,
              displayedAt: effectiveDisplayedAt.toISOString(),
              acknowledgedAt: now.toISOString(),
            },
          },
        });
      }

      const ackName = this.displayNameOf(updated.recipient);
      await tx.notification.create({
        data: {
          userId: event.userId,
          type: NotificationType.SAFETY_ALERT,
          title: `${ackName} đã xác nhận xem cảnh báo SOS`,
          body: `Sự kiện ${event.id.slice(0, 8)} đã được ${ackName} xác nhận lúc ${now.toISOString()}.`,
          data: {
            kind: 'EMERGENCY_EVENT_ACKNOWLEDGED',
            eventId: event.id,
            recipientUserId: userId,
            recipientDisplayName: ackName,
            acknowledgedAt: now.toISOString(),
          },
        },
      });

      this.emitTrace({
        action: 'ALERT_ACKNOWLEDGED',
        milestone: 'M3_RECIPIENT_B_ACKNOWLEDGED',
        eventId,
        ownerId: event.userId,
        recipientUserId: userId,
        displayedAt: effectiveDisplayedAt.toISOString(),
        acknowledgedAt: now.toISOString(),
      });

      return {
        eventId,
        recipientUserId: userId,
        deliveryStatus: updated.status,
        displayedAt: updated.displayedAt,
        acknowledgedAt: updated.acknowledgedAt,
        idempotent: false,
      };
    });
  }
}
