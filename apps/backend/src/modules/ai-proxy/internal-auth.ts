import { createHmac, randomUUID } from 'crypto';
import { Injectable, HttpException, HttpStatus, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import axios from 'axios';
import { AiProxyService, formatUpstreamDetail } from './ai-proxy.service';

export const INTERNAL_ASSERTION_HEADER = 'X-WanderAI-Internal-Assertion';
export const EXPECTED_ISSUER = 'wanderai-backend';
export const EXPECTED_AUDIENCE = 'wanderai-ai-service';
export const MIN_INTERNAL_SECRET_LENGTH = 32;
export const MIN_INTERNAL_SECRET_UNIQUE_CHARS = 8;

const DISALLOWED_INTERNAL_SECRETS = new Set([
  'super-secret',
  'wanderai-dev-jwt-secret-2026',
  'wanderai-dev-refresh-secret-2026',
  'wanderai-jwt-secret-change-in-production',
  'wanderai-refresh-secret-change-in-production',
  '<replace_with_distinct_internal_service_secret_min_32_chars>',
  'dummy-key-not-used-in-ci',
  'dummy-key-for-openapi-export',
  'changeme',
  'secret',
  'password',
]);

function base64UrlEncode(input: Buffer | string): string {
  const buf = typeof input === 'string' ? Buffer.from(input, 'utf8') : input;
  return buf
    .toString('base64')
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/g, '');
}

export function validateInternalAuthSecret(
  rawSecret: unknown,
  jwtSecret?: unknown,
  jwtRefreshSecret?: unknown,
): string {
  if (typeof rawSecret !== 'string' || rawSecret.trim().length === 0) {
    throw new Error(
      'Invalid internal auth configuration: AI_INTERNAL_AUTH_SECRET is required.',
    );
  }

  const secret = rawSecret.trim();
  const normalized = secret.toLowerCase();

  if (
    DISALLOWED_INTERNAL_SECRETS.has(normalized) ||
    normalized.startsWith('<replace_with_') ||
    normalized.includes('change-in-production') ||
    normalized.includes('wanderai-dev-')
  ) {
    throw new Error(
      'Invalid internal auth configuration: AI_INTERNAL_AUTH_SECRET uses a disallowed placeholder.',
    );
  }

  if (secret.length < MIN_INTERNAL_SECRET_LENGTH) {
    throw new Error(
      `Invalid internal auth configuration: AI_INTERNAL_AUTH_SECRET must be at least ${MIN_INTERNAL_SECRET_LENGTH} characters.`,
    );
  }

  if (new Set(secret).size < MIN_INTERNAL_SECRET_UNIQUE_CHARS) {
    throw new Error(
      'Invalid internal auth configuration: AI_INTERNAL_AUTH_SECRET lacks character diversity.',
    );
  }

  const trimmedJwt = typeof jwtSecret === 'string' ? jwtSecret.trim() : '';
  const trimmedRefresh =
    typeof jwtRefreshSecret === 'string' ? jwtRefreshSecret.trim() : '';

  if (
    (trimmedJwt && secret === trimmedJwt) ||
    (trimmedRefresh && secret === trimmedRefresh)
  ) {
    throw new Error(
      'Invalid internal auth configuration: AI_INTERNAL_AUTH_SECRET must be distinct from JWT_SECRET and JWT_REFRESH_SECRET.',
    );
  }

  return secret;
}

export interface CreateInternalAssertionParams {
  secret: unknown;
  userId: string;
  action: string;
  sessionId?: string;
  nowSeconds?: number;
  ttlSeconds?: number;
  jwtSecret?: unknown;
  jwtRefreshSecret?: unknown;
}

export function createInternalServiceAssertion(
  params: CreateInternalAssertionParams,
): string {
  const validatedSecret = validateInternalAuthSecret(
    params.secret,
    params.jwtSecret,
    params.jwtRefreshSecret,
  );

  const userId = typeof params.userId === 'string' ? params.userId.trim() : '';
  if (!userId) {
    throw new Error('Authenticated userId is required for internal assertion.');
  }

  const action = typeof params.action === 'string' ? params.action.trim() : '';
  if (!action) {
    throw new Error('Request action is required for internal assertion.');
  }

  const iat =
    typeof params.nowSeconds === 'number'
      ? Math.floor(params.nowSeconds)
      : Math.floor(Date.now() / 1000);
  const ttl =
    typeof params.ttlSeconds === 'number' ? Math.floor(params.ttlSeconds) : 60;
  const sid =
    typeof params.sessionId === 'string' && params.sessionId.trim()
      ? params.sessionId.trim()
      : '';

  // Keep keys sorted alphabetically to match FastAPI canonical JSON encoding
  const canonicalPayload = {
    act: action,
    aud: EXPECTED_AUDIENCE,
    exp: iat + ttl,
    iat,
    iss: EXPECTED_ISSUER,
    sid,
    sub: userId,
  };

  const payloadB64 = base64UrlEncode(JSON.stringify(canonicalPayload));
  const signingInput = `v1.${payloadB64}`;
  const sigBytes = createHmac('sha256', validatedSecret)
    .update(signingInput, 'ascii')
    .digest();
  const sigB64 = base64UrlEncode(sigBytes);

  return `v1.${payloadB64}.${sigB64}`;
}

/**
 * Hardened AI Chat Proxy extending AiProxyService while keeping ai-proxy.service.ts
 * byte-identical to the frozen W06 planner audit baseline.
 */
@Injectable()
export class AiChatProxyService extends AiProxyService {
  private readonly logger = new Logger(AiChatProxyService.name);
  private readonly internalConfigService: ConfigService;
  private readonly internalAiServiceUrl: string;

  constructor(configService: ConfigService) {
    super(configService);
    this.internalConfigService = configService;
    this.internalAiServiceUrl = configService.get(
      'AI_SERVICE_URL',
      'http://localhost:8000',
    );
  }

  private buildSignedInternalHeaders(
    userId: string,
    action: string,
    sessionId?: string,
    ttlSeconds: number = 60,
  ): Record<string, string> {
    const trimmedUserId = typeof userId === 'string' ? userId.trim() : '';
    if (!trimmedUserId) {
      throw new HttpException(
        'Yêu cầu đăng nhập để sử dụng AI Chat.',
        HttpStatus.UNAUTHORIZED,
      );
    }

    let assertion: string;
    try {
      assertion = createInternalServiceAssertion({
        secret: this.internalConfigService.get<string>(
          'AI_INTERNAL_AUTH_SECRET',
        ),
        jwtSecret: this.internalConfigService.get<string>('JWT_SECRET'),
        jwtRefreshSecret:
          this.internalConfigService.get<string>('JWT_REFRESH_SECRET'),
        userId: trimmedUserId,
        action,
        sessionId,
        ttlSeconds,
      });
    } catch {
      throw new HttpException(
        {
          message: 'Dịch vụ AI chưa được cấu hình khóa xác thực nội bộ.',
          errorCode: 'AI_INTERNAL_AUTH_MISCONFIGURED',
        },
        HttpStatus.SERVICE_UNAVAILABLE,
      );
    }

    return {
      [INTERNAL_ASSERTION_HEADER]: assertion,
    };
  }

  override async chat(
    message: string,
    sessionId?: string,
    userId?: string,
    placeId?: string,
    placeName?: string,
  ) {
    const requestId = randomUUID();
    const startedAt = Date.now();
    const normalizedSessionId =
      typeof sessionId === 'string' && sessionId.trim().length > 0
        ? sessionId.trim()
        : undefined;
    const normalizedPlaceId =
      typeof placeId === 'string' && placeId.trim().length > 0
        ? placeId.trim()
        : undefined;
    const normalizedPlaceName =
      typeof placeName === 'string' && placeName.trim().length > 0
        ? placeName.trim()
        : undefined;
    const rawTimeout = Number(
      this.internalConfigService.get('AI_CHAT_TIMEOUT_MS', '50000'),
    );
    const chatTimeoutMs =
      Number.isFinite(rawTimeout) && rawTimeout > 0 ? rawTimeout : 50000;
    const ttlSeconds = Math.max(120, Math.ceil(chatTimeoutMs / 1000) + 30);
    const headers = {
      ...this.buildSignedInternalHeaders(
        userId ?? '',
        'POST:/chat',
        normalizedSessionId,
        ttlSeconds,
      ),
      'X-Request-Id': requestId,
    };

    try {
      const response = await axios.post(
        `${this.internalAiServiceUrl}/chat`,
        {
          message,
          session_id: normalizedSessionId,
          user_id: userId?.trim(),
          ...(normalizedPlaceId ? { place_id: normalizedPlaceId } : {}),
          ...(normalizedPlaceName ? { place_name: normalizedPlaceName } : {}),
        },
        {
          timeout: chatTimeoutMs,
          headers,
        },
      );

      const durationMs = Date.now() - startedAt;
      const fallbackMode =
        response.headers?.['x-wandy-fallback-mode'] ?? 'none';
      this.logger.log(
        `[AI_CHAT_PROXY_TRACE] requestId=${requestId} sessionId=${normalizedSessionId ?? 'new'} placeId=${normalizedPlaceId ?? 'none'} status=${response.status} fallback=${fallbackMode} durationMs=${durationMs}`,
      );
      return response.data;
    } catch (error) {
      const durationMs = Date.now() - startedAt;
      if (axios.isAxiosError(error) && error.response) {
        const status = error.response.status;
        const rawDetail =
          error.response.data?.detail ?? error.response.data?.message;

        if (typeof rawDetail === 'object' && rawDetail !== null) {
          const detailObj = rawDetail as Record<string, unknown>;
          const errorCode =
            typeof detailObj.errorCode === 'string' &&
            detailObj.errorCode.trim().length > 0
              ? detailObj.errorCode.trim()
              : status === 429
                ? 'PROVIDER_RATE_LIMITED'
                : status === 503
                  ? 'PROVIDER_OVERLOADED'
                  : 'PROVIDER_ERROR';
          const formattedMsg = formatUpstreamDetail(
            detailObj.message ?? rawDetail,
            'Dịch vụ AI gặp sự cố khi xử lý tin nhắn.',
          );
          const retryHeader = error.response.headers?.['retry-after'];
          const parsedHeaderRetry = retryHeader ? Number(retryHeader) : NaN;
          const retryAfterSeconds =
            typeof detailObj.retryAfterSeconds === 'number' &&
            detailObj.retryAfterSeconds > 0
              ? Math.ceil(detailObj.retryAfterSeconds)
              : Number.isFinite(parsedHeaderRetry) && parsedHeaderRetry > 0
                ? Math.ceil(parsedHeaderRetry)
                : undefined;

          this.logger.warn(
            `[AI_CHAT_PROXY_TRACE] requestId=${requestId} sessionId=${normalizedSessionId ?? 'new'} placeId=${normalizedPlaceId ?? 'none'} layer=ai-service status=${status} errorCode=${errorCode} retryAfter=${retryAfterSeconds ?? 'none'} durationMs=${durationMs}`,
          );
          throw new HttpException(
            {
              message: formattedMsg,
              errorCode,
              ...(retryAfterSeconds !== undefined ? { retryAfterSeconds } : {}),
              requestId,
            },
            status,
          );
        }

        this.logger.warn(
          `[AI_CHAT_PROXY_TRACE] requestId=${requestId} sessionId=${normalizedSessionId ?? 'new'} placeId=${normalizedPlaceId ?? 'none'} layer=ai-service status=${status} durationMs=${durationMs}`,
        );
        throw new HttpException(
          formatUpstreamDetail(
            rawDetail,
            'Dịch vụ AI gặp sự cố khi xử lý tin nhắn.',
          ),
          status,
        );
      }
      if (
        axios.isAxiosError(error) &&
        (error.code === 'ECONNABORTED' || error.code === 'ETIMEDOUT')
      ) {
        this.logger.error(
          `[AI_CHAT_PROXY_TRACE] requestId=${requestId} sessionId=${normalizedSessionId ?? 'new'} layer=backend->ai-service status=504 errorCode=AI_PROXY_TIMEOUT durationMs=${durationMs}`,
        );
        throw new HttpException(
          {
            message: 'AI phản hồi quá thời gian chờ. Vui lòng thử lại.',
            errorCode: 'AI_PROXY_TIMEOUT',
            requestId,
          },
          HttpStatus.GATEWAY_TIMEOUT,
        );
      }
      this.logger.error(
        `[AI_CHAT_PROXY_TRACE] requestId=${requestId} sessionId=${normalizedSessionId ?? 'new'} layer=backend->ai-service status=503 errorCode=AI_SERVICE_UNREACHABLE code=${axios.isAxiosError(error) ? error.code : 'UNKNOWN'} durationMs=${durationMs}`,
      );
      throw new HttpException(
        {
          message:
            'Dịch vụ trợ lý AI nội bộ không phản hồi. Vui lòng thử lại sau ít giây.',
          errorCode: 'AI_SERVICE_UNREACHABLE',
          requestId,
        },
        HttpStatus.SERVICE_UNAVAILABLE,
      );
    }
  }

  async clearChatSession(sessionId: string, userId?: string) {
    const trimmedSessionId =
      typeof sessionId === 'string' ? sessionId.trim() : '';
    if (!trimmedSessionId) {
      throw new HttpException(
        'session_id không hợp lệ.',
        HttpStatus.BAD_REQUEST,
      );
    }

    const encodedSessionId = encodeURIComponent(trimmedSessionId);
    const headers = this.buildSignedInternalHeaders(
      userId ?? '',
      `DELETE:/chat/${encodedSessionId}`,
      trimmedSessionId,
    );

    try {
      const response = await axios.delete(
        `${this.internalAiServiceUrl}/chat/${encodedSessionId}`,
        {
          timeout: 10000,
          headers,
        },
      );
      return response.data;
    } catch (error) {
      if (axios.isAxiosError(error) && error.response) {
        const rawDetail =
          error.response.data?.detail ?? error.response.data?.message;
        throw new HttpException(
          formatUpstreamDetail(
            rawDetail,
            'Không thể xóa lịch sử phiên trò chuyện.',
          ),
          error.response.status,
        );
      }
      throw new HttpException(
        'AI Service không phản hồi. Vui lòng thử lại.',
        HttpStatus.SERVICE_UNAVAILABLE,
      );
    }
  }
}
