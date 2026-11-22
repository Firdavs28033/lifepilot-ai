"""ai action engine

Revision ID: 0004
Revises: 0003
Create Date: 2026-11-22 12:00:00+00:00

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0004"
down_revision: str | None = "0003"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

_NEW = (
    "status IN ('proposed', 'validated', 'previewed', 'executing', 'executed', "
    "'rejected', 'expired', 'conflict', 'failed')"
)
_OLD = "status IN ('pending', 'confirmed', 'rejected', 'expired', 'failed')"


def upgrade() -> None:
    # Prompt 006.1 action lifecycle (docs/AI_ACTION_PROTOCOL.md). Additive columns; existing
    # proposals keep their meaning: pending → validated (revision 1), confirmed → executed.
    with op.batch_alter_table("ai_action_proposals") as batch:
        batch.add_column(sa.Column("original_payload", sa.JSON(), nullable=True))
        batch.add_column(sa.Column("explanation", sa.String(length=500), nullable=True))
        batch.add_column(sa.Column("evidence", sa.JSON(), nullable=True))
        batch.add_column(
            sa.Column("revision", sa.Integer(), nullable=False, server_default="1")
        )
        batch.add_column(sa.Column("validated_revision", sa.Integer(), nullable=True))
        batch.add_column(sa.Column("validation", sa.JSON(), nullable=True))
        batch.add_column(
            sa.Column("edited", sa.Boolean(), nullable=False, server_default=sa.false())
        )
        batch.add_column(sa.Column("idempotency_key", sa.String(length=64), nullable=True))
        batch.add_column(sa.Column("undo", sa.JSON(), nullable=True))
        batch.add_column(sa.Column("executed_at", sa.DateTime(timezone=True), nullable=True))
        batch.add_column(sa.Column("undone_at", sa.DateTime(timezone=True), nullable=True))
        batch.drop_constraint(op.f("ck_ai_action_proposals_status_valid"), type_="check")
    op.execute(
        "UPDATE ai_action_proposals SET status = 'validated', validated_revision = 1 "
        "WHERE status = 'pending'"
    )
    op.execute(
        "UPDATE ai_action_proposals SET status = 'executed', executed_at = decided_at "
        "WHERE status = 'confirmed'"
    )
    with op.batch_alter_table("ai_action_proposals") as batch:
        batch.create_check_constraint("status_valid", _NEW)
        batch.create_unique_constraint(
            op.f("uq_ai_action_proposals_user_id"), ["user_id", "idempotency_key"]
        )


def downgrade() -> None:
    with op.batch_alter_table("ai_action_proposals") as batch:
        batch.drop_constraint(op.f("uq_ai_action_proposals_user_id"), type_="unique")
        batch.drop_constraint(op.f("ck_ai_action_proposals_status_valid"), type_="check")
    op.execute(
        "UPDATE ai_action_proposals SET status = 'pending' "
        "WHERE status IN ('proposed', 'validated', 'previewed', 'conflict')"
    )
    op.execute(
        "UPDATE ai_action_proposals SET status = 'confirmed' "
        "WHERE status IN ('executing', 'executed')"
    )
    with op.batch_alter_table("ai_action_proposals") as batch:
        batch.create_check_constraint("status_valid", _OLD)
        for column in (
            "undone_at",
            "executed_at",
            "undo",
            "idempotency_key",
            "edited",
            "validation",
            "validated_revision",
            "revision",
            "evidence",
            "explanation",
            "original_payload",
        ):
            batch.drop_column(column)
