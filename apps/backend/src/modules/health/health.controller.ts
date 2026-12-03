import { Controller, Get } from '@nestjs/common';
import { ApiTags, ApiOperation } from '@nestjs/swagger';
import axios from 'axios';
import { execSync } from 'child_process';

function resolveRepoShortCommit(fallbackEnv?: string): string {
  try {
    const out = execSync('git rev-parse --short HEAD', {
      cwd: __dirname,
      stdio: ['ignore', 'pipe', 'ignore'],
      timeout: 1500,
    })
      .toString('utf8')
      .trim();
    if (out) return out;
  } catch {
    // ignore and use env fallback
  }
  return fallbackEnv || 'staging-g1-g9-0212';
}

const RUNTIME_BACKEND_COMMIT = resolveRepoShortCommit(
  process.env.BACKEND_GIT_COMMIT,
);

@ApiTags('Health')
@Controller('health')
export class HealthController {
  @Get()
  @ApiOperation({ summary: 'Check API health status and pinned runtime version' })
  async check() {
    const aiServiceUrl = (process.env.AI_SERVICE_URL || 'http://127.0.0.1:8000').trim();
    let aiService: Record<string, unknown> = {
      reachable: false,
      status: 'unreachable',
      errorCode: 'AI_SERVICE_UNREACHABLE',
    };
    try {
      const aiRes = await axios.get(`${aiServiceUrl}/health`, { timeout: 1500 });
      const aiPin = aiRes.data?.release_pin ?? {};
      aiService = {
        reachable: aiRes.status === 200,
        status: aiRes.data?.status ?? 'ok',
        chatModel: aiPin.chat_model ?? null,
        plannerModel: aiPin.planner_model ?? null,
        aiCommit: aiPin.ai_commit ?? null,
      };
    } catch {
      aiService = {
        reachable: false,
        status: 'unreachable',
        errorCode: 'AI_SERVICE_UNREACHABLE',
      };
    }

    return {
      status: 'ok',
      timestamp: new Date().toISOString(),
      version: '1.0.0',
      service: 'gomate-nestjs-backend',
      aiService,
      releasePin: {
        backendCommit: RUNTIME_BACKEND_COMMIT,
        aiServiceCommit:
          (typeof aiService.aiCommit === 'string' && aiService.aiCommit) ||
          RUNTIME_BACKEND_COMMIT,
        compatibleMobileCommits: [
          '39a36ab (rc/4g-integration-candidate)',
          'fe7ee9b6 (PR #128)',
          'becadf79 (PR #127)',
          'b2f79ba8 (PR #126)',
        ],
        latestPrismaMigration:
          '20261202193000_add_sos_push_devices_and_provider_state',
        dataBatches: [
          'gomate_places_freeze_v2:759_pois',
          'lo1_lo2_verified_media:48_of_759_pois_100_photos',
          'halong_operational_batch1_v1:5_priority_pois_28_of_189_street_addr',
        ],
        features: {
          wandyStartupPrewarm: true,
          dayCountIntent3Cases: true,
          sosPushDeviceBindingAnd3Milestones: true,
          strictStagingSmtpError: ['1', 'true', 'yes', 'on'].includes(
            (process.env.MAIL_STRICT_DELIVERY || '').trim().toLowerCase(),
          ),
          mailTransport: process.env.SMTP_HOST?.trim() ? 'smtp' : 'noop',
          youtubeLiveConfigured: Boolean(process.env.YOUTUBE_API_KEY?.trim()),
        },
      },
    };
  }
}
