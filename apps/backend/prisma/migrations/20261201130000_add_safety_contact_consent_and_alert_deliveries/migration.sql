-- Trusted Contact Account Linking, Explicit Consent & 3-Milestone Emergency Alert Delivery
-- Fully idempotent migration SQL.

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'SafetyContactConsentStatus') THEN
    CREATE TYPE "SafetyContactConsentStatus" AS ENUM (
      'UNLINKED',
      'PENDING',
      'ACCEPTED',
      'DECLINED',
      'REVOKED'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'EmergencyDeliveryStatus') THEN
    CREATE TYPE "EmergencyDeliveryStatus" AS ENUM (
      'PENDING_DISPLAY',
      'DISPLAYED',
      'ACKNOWLEDGED',
      'REVOKED'
    );
  END IF;
END $$;

ALTER TABLE "safety_contacts"
  ADD COLUMN IF NOT EXISTS "linked_user_id" UUID,
  ADD COLUMN IF NOT EXISTS "consent_status" "SafetyContactConsentStatus" NOT NULL DEFAULT 'UNLINKED',
  ADD COLUMN IF NOT EXISTS "notification_id" UUID,
  ADD COLUMN IF NOT EXISTS "invited_at" TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS "responded_at" TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS "revoked_at" TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP;

CREATE UNIQUE INDEX IF NOT EXISTS "safety_contacts_notification_id_key"
  ON "safety_contacts"("notification_id");

CREATE INDEX IF NOT EXISTS "safety_contacts_linked_user_id_consent_status_idx"
  ON "safety_contacts"("linked_user_id", "consent_status");

ALTER TABLE "emergency_events"
  ADD COLUMN IF NOT EXISTS "client_request_id" VARCHAR(128),
  ADD COLUMN IF NOT EXISTS "resend_count" INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS "last_resent_at" TIMESTAMPTZ;

CREATE UNIQUE INDEX IF NOT EXISTS "emergency_events_user_id_client_request_id_key"
  ON "emergency_events"("user_id", "client_request_id");

CREATE INDEX IF NOT EXISTS "emergency_events_user_id_created_at_idx"
  ON "emergency_events"("user_id", "created_at" DESC);

CREATE TABLE IF NOT EXISTS "emergency_event_recipients" (
  "id" UUID NOT NULL DEFAULT gen_random_uuid(),
  "event_id" UUID NOT NULL,
  "contact_id" UUID,
  "recipient_user_id" UUID NOT NULL,
  "notification_id" UUID,
  "status" "EmergencyDeliveryStatus" NOT NULL DEFAULT 'PENDING_DISPLAY',
  "dispatched_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "displayed_at" TIMESTAMPTZ,
  "acknowledged_at" TIMESTAMPTZ,
  "revoked_at" TIMESTAMPTZ,
  "resend_count" INTEGER NOT NULL DEFAULT 0,
  "last_resent_at" TIMESTAMPTZ,
  "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "emergency_event_recipients_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX IF NOT EXISTS "emergency_event_recipients_notification_id_key"
  ON "emergency_event_recipients"("notification_id");

CREATE UNIQUE INDEX IF NOT EXISTS "emergency_event_recipients_event_id_recipient_user_id_key"
  ON "emergency_event_recipients"("event_id", "recipient_user_id");

CREATE INDEX IF NOT EXISTS "emergency_event_recipients_recipient_user_id_status_created_idx"
  ON "emergency_event_recipients"("recipient_user_id", "status", "created_at" DESC);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'safety_contacts_linked_user_id_fkey'
  ) THEN
    ALTER TABLE "safety_contacts"
      ADD CONSTRAINT "safety_contacts_linked_user_id_fkey"
      FOREIGN KEY ("linked_user_id") REFERENCES "users"("id")
      ON DELETE SET NULL ON UPDATE CASCADE;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'safety_contacts_notification_id_fkey'
  ) THEN
    ALTER TABLE "safety_contacts"
      ADD CONSTRAINT "safety_contacts_notification_id_fkey"
      FOREIGN KEY ("notification_id") REFERENCES "notifications"("id")
      ON DELETE SET NULL ON UPDATE CASCADE;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'emergency_events_user_id_fkey'
  ) THEN
    ALTER TABLE "emergency_events"
      ADD CONSTRAINT "emergency_events_user_id_fkey"
      FOREIGN KEY ("user_id") REFERENCES "users"("id")
      ON DELETE CASCADE ON UPDATE CASCADE;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'emergency_event_recipients_event_id_fkey'
  ) THEN
    ALTER TABLE "emergency_event_recipients"
      ADD CONSTRAINT "emergency_event_recipients_event_id_fkey"
      FOREIGN KEY ("event_id") REFERENCES "emergency_events"("id")
      ON DELETE CASCADE ON UPDATE CASCADE;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'emergency_event_recipients_contact_id_fkey'
  ) THEN
    ALTER TABLE "emergency_event_recipients"
      ADD CONSTRAINT "emergency_event_recipients_contact_id_fkey"
      FOREIGN KEY ("contact_id") REFERENCES "safety_contacts"("id")
      ON DELETE SET NULL ON UPDATE CASCADE;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'emergency_event_recipients_recipient_user_id_fkey'
  ) THEN
    ALTER TABLE "emergency_event_recipients"
      ADD CONSTRAINT "emergency_event_recipients_recipient_user_id_fkey"
      FOREIGN KEY ("recipient_user_id") REFERENCES "users"("id")
      ON DELETE CASCADE ON UPDATE CASCADE;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'emergency_event_recipients_notification_id_fkey'
  ) THEN
    ALTER TABLE "emergency_event_recipients"
      ADD CONSTRAINT "emergency_event_recipients_notification_id_fkey"
      FOREIGN KEY ("notification_id") REFERENCES "notifications"("id")
      ON DELETE SET NULL ON UPDATE CASCADE;
  END IF;
END $$;
