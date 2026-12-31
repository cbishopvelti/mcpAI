"""Installs the add-on that lists connected MCP clients in the lobby's "Choose AI" window."""

from __future__ import annotations

import re
import shutil
from pathlib import Path

BRIDGE = Path(__file__).resolve().parents[3] / "modules" / "mcp_bridge"
# From the bridge's folder to the lobby's.
FILES = {
    "lobby/gui_mcp_ai_list.lua": "Widgets/gui_mcp_ai_list.lua",
    "client_names.lua": "mcp_bridge/client_names.lua",
    "codes.lua": "mcp_bridge/codes.lua",
    "client_setup.lua": "mcp_bridge/client_setup.lua",
    "instructions.lua": "mcp_bridge/instructions.lua",
    "lessons.lua": "mcp_bridge/lessons.lua",
    "listener.lua": "mcp_bridge/listener.lua",
    "lobby/lessons_window.lua": "mcp_bridge/lessons_window.lua",
    "lobby/picks.lua": "mcp_bridge/picks.lua",
    "lobby/scripts_window.lua": "mcp_bridge/scripts_window.lua",
    "scripts/library.lua": "mcp_bridge/library.lua",
    "scripts/ready_made.lua": "mcp_bridge/ready_made.lua",
    "lobby/text_area.lua": "mcp_bridge/text_area.lua",
    "lobby/text_editor.lua": "mcp_bridge/text_editor.lua",
    # The engine looks for mouse pointers only in `anims`, next to the lobby's folder.
    "lobby/anims/mcp_text_24_0.png": "../anims/mcp_text_24_0.png",
    "lobby/anims/mcp_text_36_0.png": "../anims/mcp_text_36_0.png",
}
CONFIG = "Config/IGL_data.lua"
# The lobby's own switch for widgets that did not come with it, for which it has no button.
SETTING = "loadLocalWidgets"


class InstallError(Exception):
    pass


def find_data_folder() -> Path | None:
    """The data folder of the game that this repository is in, as `games/mcpAI.sdd`."""
    for folder in BRIDGE.parents:
        if folder.name == "games":
            return folder.parent
    return None


def allow_widgets(config: str) -> str:
    """The lobby's configuration, with local widgets turned on and all else as it was."""
    config, count = re.subn(rf"(\b{SETTING}\s*=\s*)(?:true|false)", r"\g<1>true", config)
    if count == 0:
        config, count = re.subn(r'(\["Chili lobby"\]\s*=\s*\{)', rf"\g<1>\n\t\t{SETTING} = true,", config, count=1)
    if count == 0:
        raise InstallError("The lobby's configuration has an unknown form, so nothing was installed.")
    return config


def install(data_folder: Path | None) -> Path:
    """Copy the add-on into the lobby's folder. Returns that folder."""
    data_folder = data_folder or find_data_folder()
    if data_folder is None:
        raise InstallError("Give the data folder of the game, the one that holds `games` and `LuaMenu`.")
    lobby = data_folder / "LuaMenu"
    config = lobby / CONFIG
    if not config.is_file():
        raise InstallError(f"There is no {config}. Start the lobby from that folder once, close it, and try again.")
    text = allow_widgets(config.read_text(encoding="utf-8"))
    for source, target in FILES.items():
        (lobby / target).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(BRIDGE / source, lobby / target)
    config.write_text(text, encoding="utf-8")
    return lobby
