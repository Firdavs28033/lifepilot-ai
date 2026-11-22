"""telegram identity and email-less accounts

Revision ID: 0005
Revises: 0004
Create Date: 2026-11-22 15:00:00+00:00

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0005"
down_revision: str | None = "0004"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

_PROVIDERS_NEW = "provider IN ('google', 'apple', 'telegram')"
_PROVIDERS_OLD = "provider IN ('google', 'apple')"


def upgrade() -> None:
    # Prompt 006.2 (docs/TELEGRAM_AUTH_SETUP.md). Additive: existing rows keep their values.
    with op.batch_alter_table("users") as batch:
        batch.alter_column("email", existing_type=sa.String(length=320), nullable=True)
        batch.alter_column("normalized_email", existing_type=sa.String(length=320), nullable=True)
        batch.add_column(sa.Column("pending_email", sa.String(length=320), nullable=True))
    with op.batch_alter_table("external_identities") as batch:
        batch.drop_constraint(op.f("ck_external_identities_provider_valid"), type_="check")
        batch.create_check_constraint("provider_valid", _PROVIDERS_NEW)
    op.create_table(
        "external_auth_transactions",
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("provider", sa.String(length=16), nullable=False),
        sa.Column("purpose", sa.String(length=8), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=True),
        sa.Column("state_hash", sa.String(length=64), nullable=False),
        sa.Column("app_challenge", sa.String(length=64), nullable=False),
        sa.Column("handoff_hash", sa.String(length=64), nullable=True),
        sa.Column("status", sa.String(length=16), nullable=False),
        sa.Column("failure", sa.String(length=16), nullable=True),
        sa.Column("provider_subject", sa.String(length=255), nullable=True),
        sa.Column("profile_name", sa.String(length=80), nullable=True),
        sa.Column("device_label", sa.String(length=80), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("completed_at", sa.DateTime(timezone=True), nullable=True),
        sa.CheckConstraint(
            "purpose IN ('login', 'link')",
            name=op.f("ck_external_auth_transactions_purpose_valid"),
        ),
        sa.CheckConstraint(
            "status IN ('started', 'authorized', 'failed', 'completed')",
            name=op.f("ck_external_auth_transactions_status_valid"),
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["users.id"],
            name=op.f("fk_external_auth_transactions_user_id_users"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_external_auth_transactions")),
        sa.UniqueConstraint("state_hash", name=op.f("uq_external_auth_transactions_state_hash")),
        sa.UniqueConstraint(
            "handoff_hash", name=op.f("uq_external_auth_transactions_handoff_hash")
        ),
    )
    op.create_index(
        "ix_external_auth_transactions_expires_at",
        "external_auth_transactions",
        ["expires_at"],
        unique=False,
    )
    op.create_index(
        op.f("ix_external_auth_transactions_user_id"),
        "external_auth_transactions",
        ["user_id"],
        unique=False,
    )


def downgrade() -> None:
    # Never drop user data: refuse when accounts depend on this revision.
    bind = op.get_bind()
    blocked = bind.execute(
        sa.text(
            "SELECT (SELECT count(*) FROM users WHERE email IS NULL) + "
            "(SELECT count(*) FROM external_identities WHERE provider = 'telegram')"
        )
    ).scalar()
    if blocked:
        raise RuntimeError(
            "downgrade 0005 refused: email-less accounts or Telegram identities exist"
        )
    op.drop_index(
        op.f("ix_external_auth_transactions_user_id"), table_name="external_auth_transactions"
    )
    op.drop_index("ix_external_auth_transactions_expires_at", table_name="external_auth_transactions")
    op.drop_table("external_auth_transactions")
    with op.batch_alter_table("external_identities") as batch:
        batch.drop_constraint(op.f("ck_external_identities_provider_valid"), type_="check")
        batch.create_check_constraint("provider_valid", _PROVIDERS_OLD)
    with op.batch_alter_table("users") as batch:
        batch.drop_column("pending_email")
        batch.alter_column("normalized_email", existing_type=sa.String(length=320), nullable=False)
        batch.alter_column("email", existing_type=sa.String(length=320), nullable=False)
