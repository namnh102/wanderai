-- CreateTable: push_devices bound strictly to authenticated user accounts
CREATE TABLE IF NOT EXISTS "push_devices" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "user_id" UUID NOT NULL,
    "device_id" VARCHAR(128) NOT NULL,
    "push_token" VARCHAR(512) NOT NULL,
    "platform" VARCHAR(24) NOT NULL DEFAULT 'android',
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "bound_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "unbound_at" TIMESTAMPTZ,
    "unbind_reason" VARCHAR(64),
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "push_devices_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX IF NOT EXISTS "push_devices_user_id_device_id_key" ON "push_devices"("user_id", "device_id");
CREATE INDEX IF NOT EXISTS "push_devices_user_id_is_active_idx" ON "push_devices"("user_id", "is_active");
CREATE INDEX IF NOT EXISTS "push_devices_push_token_idx" ON "push_devices"("push_token");

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'push_devices_user_id_fkey'
    ) THEN
        ALTER TABLE "push_devices"
            ADD CONSTRAINT "push_devices_user_id_fkey"
            FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;
    END IF;
END $$;

-- AlterTable: emergency_event_recipients — track provider acceptance independently from Device B display
ALTER TABLE "emergency_event_recipients"
    ADD COLUMN IF NOT EXISTS "push_provider_status" VARCHAR(48) NOT NULL DEFAULT 'NOT_ATTEMPTED',
    ADD COLUMN IF NOT EXISTS "push_provider_accepted_at" TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS "push_provider_message_id" VARCHAR(255),
    ADD COLUMN IF NOT EXISTS "push_target_device_count" INTEGER NOT NULL DEFAULT 0;
