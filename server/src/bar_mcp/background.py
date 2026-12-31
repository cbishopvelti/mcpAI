"""Waiting as an MCP task: the call returns at once, and the client fetches the update when there is one.

Only for clients that say with the call that they support the tasks extension. For all others a wait stays an ordinary call.
https://github.com/modelcontextprotocol/ext-tasks
"""

from __future__ import annotations

import asyncio
import secrets
from collections.abc import Sequence
from contextvars import ContextVar
from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Any

from mcp import types
from mcp.server.context import CallNext, HandlerResult, ServerRequestContext
from mcp.server.extension import Extension, MethodBinding
from mcp.shared.exceptions import MCPError
from pydantic import Field

from bar_mcp.tools import WAIT_FOR_UPDATE

POLL_SECONDS = 1.0
# How long a client may take to fetch a result.
KEEP_SECONDS = 10 * 60.0
INTERNAL_ERROR = -32603
INVALID_PARAMS = -32602

STATUS = (
    "Waiting in the background. The update comes to you by itself. Until then go on giving orders, and do not call "
    "wait_for_update again. If you have nothing to do, end your turn."
)

# Whether the wait that is running holds up nothing, and so may be long.
in_background: ContextVar[bool] = ContextVar("in_background", default=False)


class TaskParams(types.RequestParams):
    task_id: str = Field(alias="taskId")


@dataclass
class Wait:
    work: asyncio.Task[HandlerResult]
    task_id: str = field(default_factory=lambda: secrets.token_urlsafe(16))
    created: str = field(default_factory=lambda: now())
    updated: str = field(default_factory=lambda: now())

    def describe(self) -> dict[str, Any]:
        task: dict[str, Any] = {
            "taskId": self.task_id,
            "status": "working",
            "createdAt": self.created,
            "lastUpdatedAt": self.updated,
            "ttlMs": None,
            "pollIntervalMs": int(POLL_SECONDS * 1000),
        }
        if not self.work.done():
            return task | {"statusMessage": STATUS}
        if self.work.cancelled():
            return task | {"status": "cancelled"}
        if (error := self.work.exception()) is not None:
            return task | {"status": "failed", "error": {"code": INTERNAL_ERROR, "message": str(error)}}
        result = self.work.result()
        assert isinstance(result, types.CallToolResult)
        dumped = result.model_dump(by_alias=True, mode="json", exclude_none=True)
        return task | {"status": "completed", "result": dumped}


class BackgroundWaits(Extension):
    identifier = "io.modelcontextprotocol/tasks"

    def __init__(self) -> None:
        self._waits: dict[str, Wait] = {}

    def methods(self) -> Sequence[MethodBinding]:
        return [
            MethodBinding("tasks/get", TaskParams, self._get),
            MethodBinding("tasks/cancel", TaskParams, self._cancel),
        ]

    async def intercept_tool_call(
        self, params: types.CallToolRequestParams, ctx: ServerRequestContext[Any, Any], call_next: CallNext
    ) -> HandlerResult:
        capabilities = ctx.session.client_capabilities
        supported = capabilities is not None and self.identifier in (capabilities.extensions or {})
        if params.name != WAIT_FOR_UPDATE or not supported:
            return await call_next(ctx)

        async def work() -> HandlerResult:
            in_background.set(True)
            return await call_next(ctx)

        wait = Wait(asyncio.create_task(work()))
        self._waits[wait.task_id] = wait
        wait.work.add_done_callback(lambda _: self._finish(wait))
        return {"resultType": "task"} | wait.describe()

    def _finish(self, wait: Wait) -> None:
        wait.updated = now()
        asyncio.get_running_loop().call_later(KEEP_SECONDS, self._waits.pop, wait.task_id, None)

    async def _get(self, ctx: ServerRequestContext[Any, Any], params: TaskParams) -> HandlerResult:
        return self._find(params).describe()

    async def _cancel(self, ctx: ServerRequestContext[Any, Any], params: TaskParams) -> HandlerResult:
        self._find(params).work.cancel()
        return {}

    def _find(self, params: TaskParams) -> Wait:
        if (wait := self._waits.get(params.task_id)) is None:
            raise MCPError(code=INVALID_PARAMS, message="There is no such task.")
        return wait

    def cancel_all(self) -> None:
        for wait in self._waits.values():
            wait.work.cancel()


def now() -> str:
    return datetime.now(UTC).isoformat(timespec="milliseconds").replace("+00:00", "Z")
