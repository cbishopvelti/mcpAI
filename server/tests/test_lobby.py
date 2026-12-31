import pytest

from bar_mcp.lobby import FILES, InstallError, install

CONFIG = 'return {\n\t["Chili lobby"] = {\n\t\tloadLocalWidgets = false,\n\t\tautoLogin = true,\n\t},\n}\n'


@pytest.fixture
def config(tmp_path):
    path = tmp_path / "LuaMenu" / "Config" / "IGL_data.lua"
    path.parent.mkdir(parents=True)
    path.write_text(CONFIG)
    return path


@pytest.mark.parametrize("before", [CONFIG, CONFIG.replace("\t\tloadLocalWidgets = false,\n", "")])
def test_installs_the_add_on_and_lets_the_lobby_load_it(tmp_path, config, before):
    config.write_text(before)
    for _ in range(2):
        lobby = install(tmp_path)
        assert all((lobby / target).is_file() for target in FILES.values())
        assert config.read_text() == CONFIG.replace("false", "true")


def test_leaves_a_folder_alone_that_it_does_not_know(tmp_path, config):
    config.write_text("return {}")
    with pytest.raises(InstallError, match="unknown form"):
        install(tmp_path)
    assert not (tmp_path / "LuaMenu" / "Widgets").exists()
    config.unlink()
    with pytest.raises(InstallError, match="Start the BAR lobby"):
        install(tmp_path)
