"""life data and sync

Revision ID: 0002
Revises: 0001
Create Date: 2026-11-21 17:25:23.386581+00:00

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0002"
down_revision: str | None = "0001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    # Phase 05 life data + sync bookkeeping (docs/DATABASE_SCHEMA.md section B). Additive only.
    op.create_table(
        "goals",
        sa.Column("title", sa.String(length=120), nullable=False),
        sa.Column("description", sa.String(length=1000), nullable=True),
        sa.Column("category", sa.String(length=20), nullable=False),
        sa.Column("target_date", sa.Date(), nullable=True),
        sa.Column("status", sa.String(length=10), nullable=False),
        sa.Column("completed_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("server_version", sa.BigInteger(), nullable=False),
        sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("client_created_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("client_updated_at", sa.DateTime(timezone=True), nullable=True),
        sa.CheckConstraint(
            "(status = 'completed') = (completed_at IS NOT NULL)",
            name=op.f("ck_goals_completed_consistent"),
        ),
        sa.CheckConstraint(
            "category IN ('career', 'education', 'health', 'finance', 'relationships', "
            "'personal_growth', 'other')",
            name=op.f("ck_goals_category_valid"),
        ),
        sa.CheckConstraint("status IN ('active', 'completed')", name=op.f("ck_goals_status_valid")),
        sa.CheckConstraint("length(title) BETWEEN 1 AND 120", name=op.f("ck_goals_title_length")),
        sa.ForeignKeyConstraint(
            ["user_id"], ["users.id"], name=op.f("fk_goals_user_id_users"), ondelete="CASCADE"
        ),
        sa.PrimaryKeyConstraint("user_id", "id", name=op.f("pk_goals")),
    )
    op.create_index(
        "ix_goals_user_id_server_version", "goals", ["user_id", "server_version"], unique=False
    )
    op.create_table(
        "habits",
        sa.Column("title", sa.String(length=80), nullable=False),
        sa.Column("description", sa.String(length=500), nullable=True),
        sa.Column("schedule_mask", sa.Integer(), nullable=False),
        sa.Column("start_date", sa.Date(), nullable=False),
        sa.Column("status", sa.String(length=10), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("server_version", sa.BigInteger(), nullable=False),
        sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("client_created_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("client_updated_at", sa.DateTime(timezone=True), nullable=True),
        sa.CheckConstraint("status IN ('active', 'archived')", name=op.f("ck_habits_status_valid")),
        sa.CheckConstraint("length(title) BETWEEN 1 AND 80", name=op.f("ck_habits_title_length")),
        sa.CheckConstraint(
            "schedule_mask BETWEEN 1 AND 127", name=op.f("ck_habits_schedule_mask_range")
        ),
        sa.ForeignKeyConstraint(
            ["user_id"], ["users.id"], name=op.f("fk_habits_user_id_users"), ondelete="CASCADE"
        ),
        sa.PrimaryKeyConstraint("user_id", "id", name=op.f("pk_habits")),
    )
    op.create_index(
        "ix_habits_user_id_server_version", "habits", ["user_id", "server_version"], unique=False
    )
    op.create_table(
        "sync_operations",
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("operation_id", sa.Uuid(), nullable=False),
        sa.Column("entity_type", sa.String(length=20), nullable=False),
        sa.Column("entity_id", sa.Uuid(), nullable=False),
        sa.Column("version", sa.BigInteger(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["users.id"],
            name=op.f("fk_sync_operations_user_id_users"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("user_id", "operation_id", name=op.f("pk_sync_operations")),
    )
    op.create_index(
        op.f("ix_sync_operations_created_at"), "sync_operations", ["created_at"], unique=False
    )
    op.create_table(
        "sync_user_state",
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("last_revision", sa.BigInteger(), nullable=False),
        sa.Column("tombstone_floor", sa.BigInteger(), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["users.id"],
            name=op.f("fk_sync_user_state_user_id_users"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("user_id", name=op.f("pk_sync_user_state")),
    )
    op.create_table(
        "tasks",
        sa.Column("title", sa.String(length=120), nullable=False),
        sa.Column("description", sa.String(length=1000), nullable=True),
        sa.Column("notes", sa.String(length=1000), nullable=True),
        sa.Column("scheduled_date", sa.Date(), nullable=False),
        sa.Column("start_minute", sa.Integer(), nullable=False),
        sa.Column("end_minute", sa.Integer(), nullable=True),
        sa.Column("priority", sa.String(length=10), nullable=False),
        sa.Column("category", sa.String(length=20), nullable=False),
        sa.Column("status", sa.String(length=10), nullable=False),
        sa.Column("completed_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("server_version", sa.BigInteger(), nullable=False),
        sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("client_created_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("client_updated_at", sa.DateTime(timezone=True), nullable=True),
        sa.CheckConstraint(
            "(status = 'completed') = (completed_at IS NOT NULL)",
            name=op.f("ck_tasks_completed_consistent"),
        ),
        sa.CheckConstraint(
            "category IN ('work', 'personal', 'health', 'learning', 'home', 'other')",
            name=op.f("ck_tasks_category_valid"),
        ),
        sa.CheckConstraint(
            "priority IN ('low', 'medium', 'high')", name=op.f("ck_tasks_priority_valid")
        ),
        sa.CheckConstraint("status IN ('open', 'completed')", name=op.f("ck_tasks_status_valid")),
        sa.CheckConstraint(
            "end_minute IS NULL OR (end_minute > start_minute AND end_minute <= 1439)",
            name=op.f("ck_tasks_end_minute_range"),
        ),
        sa.CheckConstraint("length(title) BETWEEN 1 AND 120", name=op.f("ck_tasks_title_length")),
        sa.CheckConstraint(
            "start_minute BETWEEN 0 AND 1439", name=op.f("ck_tasks_start_minute_range")
        ),
        sa.ForeignKeyConstraint(
            ["user_id"], ["users.id"], name=op.f("fk_tasks_user_id_users"), ondelete="CASCADE"
        ),
        sa.PrimaryKeyConstraint("user_id", "id", name=op.f("pk_tasks")),
    )
    op.create_index(
        "ix_tasks_user_id_server_version", "tasks", ["user_id", "server_version"], unique=False
    )
    op.create_table(
        "goal_milestones",
        sa.Column("goal_id", sa.Uuid(), nullable=False),
        sa.Column("title", sa.String(length=120), nullable=False),
        sa.Column("is_done", sa.Boolean(), nullable=False),
        sa.Column("completed_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("sort_order", sa.Integer(), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("server_version", sa.BigInteger(), nullable=False),
        sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("client_created_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("client_updated_at", sa.DateTime(timezone=True), nullable=True),
        sa.CheckConstraint(
            "is_done = (completed_at IS NOT NULL)", name=op.f("ck_goal_milestones_done_consistent")
        ),
        sa.CheckConstraint(
            "length(title) BETWEEN 1 AND 120", name=op.f("ck_goal_milestones_title_length")
        ),
        sa.CheckConstraint("sort_order >= 0", name=op.f("ck_goal_milestones_sort_order_positive")),
        sa.ForeignKeyConstraint(
            ["user_id", "goal_id"],
            ["goals.user_id", "goals.id"],
            name="fk_goal_milestones_goal_same_user",
            ondelete="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["users.id"],
            name=op.f("fk_goal_milestones_user_id_users"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("user_id", "id", name=op.f("pk_goal_milestones")),
    )
    op.create_index(
        "ix_goal_milestones_user_id_goal_id",
        "goal_milestones",
        ["user_id", "goal_id"],
        unique=False,
    )
    op.create_index(
        "ix_goal_milestones_user_id_server_version",
        "goal_milestones",
        ["user_id", "server_version"],
        unique=False,
    )
    op.create_table(
        "habit_records",
        sa.Column("habit_id", sa.Uuid(), nullable=False),
        sa.Column("record_date", sa.Date(), nullable=False),
        sa.Column("status", sa.String(length=10), nullable=False),
        sa.Column("recorded_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("server_version", sa.BigInteger(), nullable=False),
        sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("client_created_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("client_updated_at", sa.DateTime(timezone=True), nullable=True),
        sa.CheckConstraint(
            "status IN ('done', 'missed')", name=op.f("ck_habit_records_status_valid")
        ),
        sa.ForeignKeyConstraint(
            ["user_id", "habit_id"],
            ["habits.user_id", "habits.id"],
            name="fk_habit_records_habit_same_user",
            ondelete="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["users.id"],
            name=op.f("fk_habit_records_user_id_users"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("user_id", "id", name=op.f("pk_habit_records")),
        sa.UniqueConstraint("user_id", "habit_id", "record_date", name="uq_habit_records_day"),
    )
    op.create_index(
        "ix_habit_records_user_id_server_version",
        "habit_records",
        ["user_id", "server_version"],
        unique=False,
    )


def downgrade() -> None:
    # Phase 05 life data + sync bookkeeping (docs/DATABASE_SCHEMA.md section B). Additive only.
    op.drop_index("ix_habit_records_user_id_server_version", table_name="habit_records")
    op.drop_table("habit_records")
    op.drop_index("ix_goal_milestones_user_id_server_version", table_name="goal_milestones")
    op.drop_index("ix_goal_milestones_user_id_goal_id", table_name="goal_milestones")
    op.drop_table("goal_milestones")
    op.drop_index("ix_tasks_user_id_server_version", table_name="tasks")
    op.drop_table("tasks")
    op.drop_table("sync_user_state")
    op.drop_index(op.f("ix_sync_operations_created_at"), table_name="sync_operations")
    op.drop_table("sync_operations")
    op.drop_index("ix_habits_user_id_server_version", table_name="habits")
    op.drop_table("habits")
    op.drop_index("ix_goals_user_id_server_version", table_name="goals")
    op.drop_table("goals")
