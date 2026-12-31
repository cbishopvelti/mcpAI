"""Fills the pages with what the code itself says, so that the reference cannot fall behind.

A line such as `{{ tool give_orders }}` in a page is replaced. The kinds are the functions in FILLERS. The build fails
when a tool of the server is on no page, or when a page asks for something that is gone.
"""

from __future__ import annotations

import re
from pathlib import Path
from typing import Any

from bar_mcp.chats import Join, Leave
from bar_mcp.tools import (
    CALL_TOOL,
    JOIN,
    METHODS,
    ORDERS,
    WAIT_FOR_UPDATE,
    CallTool,
    JoinWithCode,
    WaitForUpdate,
    describe,
)
from mkdocs.exceptions import PluginError

ROOT = Path(__file__).resolve().parent.parent
MODULE = ROOT / "modules" / "mcp_bridge"
BRIDGE_README = "modules/mcp_bridge/README.md"
BLOB = "https://github.com/cbishopvelti/mcpAI/blob/main/"
MARKER = re.compile(r"^\{\{ (\w+) (.+?) \}\}$", re.MULTILINE)

TOOLS = METHODS | {JOIN: Join, "join_with_code": JoinWithCode, WAIT_FOR_UPDATE: WaitForUpdate, "leave": Leave, CALL_TOOL: CallTool}
RANGE_WORDS = {
    "minimum": "at least {}",
    "exclusiveMinimum": "above {}",
    "maximum": "at most {}",
    "exclusiveMaximum": "below {}",
    "minLength": "at least {} characters",
    "maxLength": "at most {} characters",
    "minItems": "at least {} items",
    "maxItems": "at most {} items",
    "pattern": "matches `{}`",
}

shown: set[str] = set()


# The tools ----------------------------------------------------------------------------------------------------------


def fill_tool(name: str) -> str:
    """A tool of the server, as the AI sees it, with its parameters and its result."""
    if name not in TOOLS:
        raise PluginError(f"The server has no tool {name}")
    shown.add(name)
    tool = describe(name, TOOLS[name])
    schema = tool.input_schema
    kind = "Acts" if name in ORDERS or name in (JOIN, "join_with_code", "leave", CALL_TOOL) else "Reads only"
    parts = [f"*{kind}.*", space_lists(tool.description or ""), list_parameters(schema)]
    if result := find_results().get(name):
        parts.append(f"**Result:** {result}")
    return "\n\n".join(parts)


def space_lists(text: str) -> str:
    """Markdown needs an empty line before a list, which the tools' descriptions leave out."""
    return re.sub(r"(?m)^(?!- |  |$)(.+)\n(?=- )", r"\1\n\n", text)


def list_parameters(schema: dict[str, Any]) -> str:
    properties = schema.get("properties", {})
    if not properties:
        return "It takes no parameters."
    definitions = schema.get("$defs", {})
    parts = [make_table(schema, definitions)]
    for name, definition in definitions.items():
        users = [key for key, value in properties.items() if name in str(value)]
        table = make_table(definition, definitions)
        parts.append(f"**Fields of `{users[0] if users else name}`**\n\n{definition.get('description', '')}\n\n{table}")
    return "\n\n".join(parts)


def make_table(schema: dict[str, Any], definitions: dict[str, Any]) -> str:
    required = schema.get("required", [])
    rows = ["| Parameter | Type | Meaning |", "| --- | --- | --- |"]
    for name, value in schema["properties"].items():
        needed = " (required)" if name in required else ""
        limits = [words.format(value[key]) for key, words in RANGE_WORDS.items() if key in value]
        meaning = value.get("description", "")
        if limits:
            meaning = f"{meaning}. " if meaning and not meaning.endswith(".") else f"{meaning} " if meaning else ""
            text = ", ".join(limits)
            meaning += text[0].upper() + text[1:]
        rows.append(f"| `{name}`{needed} | {name_type(value)} | {escape(meaning)} |")
    return "\n".join(rows)


def name_type(value: dict[str, Any]) -> str:
    if "$ref" in value:
        return "object, below"
    if "enum" in value:
        return "one of " + ", ".join(f"`{item}`" for item in value["enum"])
    if value.get("type") == "array":
        return "list of " + name_type(value.get("items", {}))
    if "anyOf" in value:
        return " or ".join(name_type(item) for item in value["anyOf"])
    return {"boolean": "true or false", "string": "text", "object": "object"}.get(value.get("type"), value.get("type", "any"))


def escape(text: str) -> str:
    return text.replace("|", "\\|").replace("\n", " ")


def find_results() -> dict[str, str]:
    """The last column of the tables of methods in the bridge's README, by method."""
    text = (ROOT / BRIDGE_README).read_text(encoding="utf-8")
    results = {}
    for line in take_section(text, "Methods").splitlines():
        cells = [cell.strip() for cell in re.split(r"(?<!\\)\|", line)[1:-1]]
        if len(cells) == 3 and (name := cells[0].strip("`")) in METHODS:
            results[name] = fix_links(cells[2], BRIDGE_README)
    return results


# Parts of other files -----------------------------------------------------------------------------------------------


def take_section(text: str, heading: str) -> str:
    """What is under a heading, up to the next one of its level or a higher one."""
    lines, level, taken, in_code = text.splitlines(), 0, [], False
    for line in lines:
        in_code ^= line.startswith("```")
        match = None if in_code else re.match(r"(#+) (.*)", line)
        if level and match and len(match[1]) <= level:
            break
        if level:
            taken.append(line)
        elif match and match[2] == heading:
            level = len(match[1])
    if not level:
        raise PluginError(f"There is no heading {heading!r} to show")
    return "\n".join(taken).strip()


def fix_links(text: str, path: str) -> str:
    """Links that work in the file itself, turned into links to the file on GitHub."""

    def fix(match: re.Match[str]) -> str:
        target = match[1]
        if target.startswith("http"):
            return match[0]
        if target.startswith("#"):
            return f"]({BLOB}{path}{target})"
        file, _, anchor = target.partition("#")
        full = (ROOT / path).parent.joinpath(file).resolve().relative_to(ROOT).as_posix()
        return f"]({BLOB}{full}{'#' + anchor if anchor else ''})"

    return re.sub(r"\]\(([^)]+)\)", fix, text)


def fill_section(argument: str) -> str:
    """A section of a README, as in `{{ section server/README.md # Updates }}`. Headings start at level 2."""
    path, heading = argument.split(" # ")
    text = fix_links(take_section((ROOT / path).read_text(encoding="utf-8"), heading), path)
    levels = [len(level) for level in re.findall(r"(?m)^(#+) ", text)]
    shift = min(levels, default=2) - 2
    return re.sub(rf"(?m)^#{{{shift}}}(#+ )", r"\1", text) if shift > 0 else text


def fill_table(argument: str) -> str:
    """The first table of a section, as in `{{ table server/README.md # Updates # Mode }}`, whose first column has that name."""
    path, heading, column = argument.split(" # ")
    text = take_section((ROOT / path).read_text(encoding="utf-8"), heading)
    match = re.search(rf"(?m)^\| `?{re.escape(column)}`? \|.*\n(?:\|.*(?:\n|$))+", text)
    if not match:
        raise PluginError(f"There is no table with {column!r} under {heading!r}")
    return fix_links(match[0], path)


def fill_script(name: str) -> str:
    """A script that comes with the add-on: what it does, and its code."""
    text = (MODULE / "scripts" / "ready_made.lua").read_text(encoding="utf-8")
    entry = re.search(rf'name = "{re.escape(name)}",\s*description = (.*?),\s*code = \[\[\n(.*?)\]\]', text, re.DOTALL)
    if not entry:
        raise PluginError(f"There is no script {name}")
    pieces = re.findall(r'"([^"]*)"|\'([^\']*)\'', entry[1])
    description = "".join(double or single for double, single in pieces)
    does, _, arguments = description.partition("args: ")
    code = "\n".join(f"    {line}".rstrip() for line in entry[2].splitlines())
    return f'{does.strip()}\n\n`args`: {arguments}\n\n??? example "The code of {name}"\n\n    ```lua\n{code}\n    ```'


def fill_instructions(role: str) -> str:
    """The text that a chat gets by default."""
    text = (MODULE / "instructions.lua").read_text(encoding="utf-8")
    match = re.search(rf"\t{role} = \[\[\n(.*?)\]\]", text, re.DOTALL)
    if not match:
        raise PluginError(f"There are no instructions for {role}")
    return f"```text\n{match[1]}\n```"


def fill_guide(prefix: str) -> str:
    """The strategy guide with the units of one faction, as in `{{ guide arm }}`, or the one of Zero-K."""
    if prefix == "zero_k":
        return fill_zero_k_guide()
    text = (MODULE / "guide.lua").read_text(encoding="utf-8")
    guide = re.search(r"local TEXT = \[\[\n(.*?)\]\]", text, re.DOTALL)
    units = re.search(rf"\t{prefix} = \{{\n(\t\tsilo.*?)\n\t\}}", text, re.DOTALL)
    if not guide or not units:
        raise PluginError(f"There is no guide for {prefix}")
    names = dict(re.findall(r'(\w+) = "(\w+)"', units[1]))

    def name(match: re.Match[str]) -> str:
        if match[1] == "energy":
            return "(Here comes the average wind of the map, and whether to build wind generators or solar collectors.)"
        return f" ({names[match[1]]})"

    return f"```text\n{re.sub(r'{(\w+)}', name, guide[1])}\n```"


def fill_zero_k_guide() -> str:
    text = (MODULE / "zero_k" / "guide.lua").read_text(encoding="utf-8")
    guide = re.search(r"local TEXT = \[\[\n(.*?)\]\]", text, re.DOTALL)
    if not guide:
        raise PluginError("There is no guide for Zero-K")
    return f"```text\n{guide[1]}\n```"


FILLERS = {
    "guide": fill_guide,
    "tool": fill_tool,
    "section": fill_section,
    "table": fill_table,
    "script": fill_script,
    "instructions": fill_instructions,
}


# What MkDocs calls --------------------------------------------------------------------------------------------------


def on_pre_build(config: Any) -> None:
    shown.clear()


def on_page_markdown(markdown: str, page: Any, config: Any, files: Any) -> str:
    def fill(match: re.Match[str]) -> str:
        if match[1] not in FILLERS:
            raise PluginError(f"{page.file.src_uri}: nothing fills {match[0]}")
        return FILLERS[match[1]](match[2])

    return MARKER.sub(fill, markdown)


def on_post_build(config: Any) -> None:
    if missing := TOOLS.keys() - shown:
        raise PluginError(f"No page shows these tools: {', '.join(sorted(missing))}")
