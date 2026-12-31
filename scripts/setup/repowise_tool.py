"""Install and run FoodSavr's local Repowise index and MCP server."""

import argparse
import asyncio
from contextlib import redirect_stdout
import fcntl
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tomllib

ROOT = Path(__file__).resolve().parents[2]
# Pin the standalone CLI. Recheck init, update and MCP behavior before bumping.
VERSION = "0.61.0"
TOOL_DIR = Path(".agents/state/repowise")
STATE = Path(".repowise/state.json")
ENV = {
    **os.environ,
    "DO_NOT_TRACK": "1",
    "REPOWISE_OFFLINE": "1",
    "REPOWISE_NO_COST_TRACKING": "1",
    "REPOWISE_SKIP_EDITOR_SETUP": "1",
    "REPOWISE_NO_SAVE_KEY": "1",
}


def cli(root):
    return root / TOOL_DIR / "bin/repowise"


def installed(root):
    if not cli(root).is_file():
        return False
    try:
        result = subprocess.run(
            [cli(root), "--version"], cwd=root, env=ENV, capture_output=True, text=True,
        )
    except OSError:
        return False
    return result.returncode == 0 and result.stdout.strip() == f"repowise, version {VERSION}"


def main_worktree(root):
    """Absolute path of the repository's primary worktree, or None outside git."""
    result = subprocess.run(
        ["git", "-C", str(root), "worktree", "list", "--porcelain"],
        capture_output=True, text=True, check=False,
    )
    if result.returncode != 0:
        return None
    for line in result.stdout.splitlines():
        if line.startswith("worktree "):
            return Path(line.removeprefix("worktree "))
    return None


def share_cli_from_main(root):
    """Symlink the pinned CLI/venv from the main checkout when this worktree lacks one."""
    if installed(root):
        return True
    target = root / TOOL_DIR
    if target.exists() or target.is_symlink():
        return installed(root)
    main = main_worktree(root)
    if main is None or main.resolve() == root.resolve():
        return False
    source = main / TOOL_DIR
    if not (source / "bin/repowise").is_file():
        return False
    target.parent.mkdir(parents=True, exist_ok=True)
    target.symlink_to(source)
    return installed(root)


def healthy(root):
    """True when the pinned CLI and a non-empty index are present (no MCP smoke)."""
    if not installed(root):
        return False
    db_path = root / ".repowise/wiki.db"
    if not (root / STATE).is_file() or not db_path.is_file():
        return False
    try:
        with sqlite3.connect(f"{db_path.resolve().as_uri()}?mode=ro", uri=True) as db:
            return db.execute("SELECT 1 FROM repositories LIMIT 1").fetchone() is not None
    except sqlite3.Error:
        return False


def install(root):
    if not installed(root):
        venv = root / TOOL_DIR
        subprocess.run(["uv", "venv", "--allow-existing", "--python", "3.12", venv], cwd=root, check=True)
        subprocess.run(
            ["uv", "pip", "install", "--python", venv / "bin/python", "--reinstall-package",
             "repowise", f"repowise=={VERSION}"],
            cwd=root, check=True,
        )
    if not installed(root):
        raise RuntimeError(f"Repowise {VERSION} installation failed")
    subprocess.run([cli(root), "telemetry", "disable"], cwd=root, env=ENV, check=True)
    refresh(root, initialize=True)


def ensure(root, *, soft=False):
    """Idempotent CLI+index for worktree creation (post-checkout / ./foodsavr work worktree).

    Shares the main checkout's CLI when possible, then installs or rebuilds the
    local index. With soft=True (git hooks), failures warn and return instead of
    aborting the checkout.
    """
    try:
        if healthy(root):
            return
        share_cli_from_main(root)
        if not installed(root) or not (root / STATE).is_file() or not (root / ".repowise/wiki.db").is_file():
            install(root)
        elif not healthy(root):
            refresh(root, initialize=True)
        if not healthy(root):
            raise RuntimeError("Repowise ensure left an unusable index. Run ./foodsavr setup knowledge setup.")
        if not soft:
            check(root)
    except (OSError, RuntimeError, ValueError, KeyError, sqlite3.Error, subprocess.SubprocessError) as exc:
        if soft:
            print(f"repowise ensure (soft): {exc}", file=sys.stderr)
            print("Worktree checkout continues; run ./foodsavr setup knowledge setup to repair.", file=sys.stderr)
            return
        raise


def refresh(root, *, initialize=False):
    if not installed(root):
        raise RuntimeError(f"Repowise {VERSION} is required. Run ./foodsavr setup knowledge setup.")
    with (root / TOOL_DIR / "index.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if (root / STATE).is_file() and (root / ".repowise/wiki.db").is_file():
            args = ["update", "--index-only", "--defer-docs", "--no-agents", "--no-workspace"]
        elif initialize:
            # No --no-seed: inside a linked worktree the CLI auto-seeds the index
            # from the main clone's base checkout, skipping unmodified files.
            args = [
                "init", "--yes", "--no-prose", "--no-editor-setup", "--no-save-key",
                "--no-workspace",
            ]
        else:
            raise RuntimeError("Repowise index missing. Run ./foodsavr setup knowledge setup.")
        # Repowise 0.61 exits 2 with "Finished with gaps" after a usable index when
        # non-fatal indexing warnings occur (e.g. truncated embeddings). Accept that
        # only when the index artifacts exist afterward.
        result = subprocess.run([cli(root), *args, root], cwd=root, env=ENV, stdout=sys.stdout)
        if result.returncode not in (0, 2):
            raise RuntimeError(f"Repowise {' '.join(args)} failed with exit {result.returncode}")
        if result.returncode == 2 and (
            not (root / STATE).is_file() or not (root / ".repowise/wiki.db").is_file()
        ):
            raise RuntimeError("Repowise finished with gaps and left no usable index")


def check(root):
    if not installed(root):
        raise RuntimeError(f"Repowise {VERSION} is required. Run ./foodsavr setup knowledge setup.")
    if not (root / STATE).is_file() or not (root / ".repowise/wiki.db").is_file():
        raise RuntimeError("Repowise index missing. Run ./foodsavr setup knowledge setup.")
    with sqlite3.connect(f"{(root / '.repowise/wiki.db').as_uri()}?mode=ro", uri=True) as db:
        if db.execute("SELECT 1 FROM repositories LIMIT 1").fetchone() is None:
            raise RuntimeError("Repowise index is empty. Run ./foodsavr setup knowledge setup.")
    subprocess.run(
        [root / TOOL_DIR / "bin/python", __file__, "smoke"], cwd=root, env=ENV,
        timeout=150, check=True,
    )


async def smoke():
    from mcp import ClientSession, StdioServerParameters
    from mcp.client.stdio import stdio_client
    from repowise.cli.platform.store import load

    if load().get("telemetry_enabled") is not False:
        raise RuntimeError("Repowise telemetry is enabled. Run ./foodsavr setup knowledge setup.")

    config = json.loads((ROOT / ".mcp.json").read_text(encoding="utf-8"))["mcpServers"]["repowise"]
    gemini = json.loads((ROOT / ".gemini/settings.json").read_text(encoding="utf-8"))
    codex = tomllib.loads((ROOT / ".codex/config.toml").read_text(encoding="utf-8"))
    grok = tomllib.loads((ROOT / ".grok/config.toml").read_text(encoding="utf-8"))
    for other in [
        gemini["mcpServers"]["repowise"],
        codex["mcp_servers"]["repowise"],
        grok["mcp_servers"]["repowise"],
    ]:
        if any(other[key] != config[key] for key in ("command", "args")):
            raise RuntimeError("Tracked Repowise MCP launcher settings differ between clients")
    async with stdio_client(StdioServerParameters(
        command=config["command"], args=[*config["args"], "--no-refresh"], cwd=ROOT, env=ENV,
    )) as (reader, writer):
        async with ClientSession(reader, writer) as session:
            await session.initialize()
            tools = await session.list_tools()
    # Tool calls in 0.61.0 write savings records. The handshake and list are
    # sufficient to verify transport and registration without collecting them.
    if "get_overview" not in {tool.name for tool in tools.tools}:
        raise RuntimeError("Repowise MCP did not register the repository tools")
    print("Repowise MCP initialized and listed the repository tools.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "action",
        choices=["setup", "ensure", "refresh", "check", "mcp", "smoke"],
    )
    parser.add_argument("--no-refresh", action="store_true", help="Launch MCP against the existing index")
    parser.add_argument(
        "--soft",
        action="store_true",
        help="For ensure: warn on failure instead of exiting non-zero (git hooks)",
    )
    args = parser.parse_args()
    action = args.action
    try:
        if action == "setup":
            install(ROOT)
            check(ROOT)
        elif action == "ensure":
            ensure(ROOT, soft=args.soft)
        elif action == "refresh":
            refresh(ROOT)
        elif action == "check":
            check(ROOT)
        elif action == "smoke":
            asyncio.run(smoke())
        else:
            # Keep all refresh output off the MCP JSON-RPC stream.
            if not args.no_refresh:
                with redirect_stdout(sys.stderr):
                    refresh(ROOT)
            os.chdir(ROOT)
            os.execve(cli(ROOT), [
                str(cli(ROOT)), "mcp", "--no-workspace", "--tools", "core,+get_overview", str(ROOT),
            ], ENV)
    except (OSError, RuntimeError, ValueError, KeyError, sqlite3.Error, subprocess.SubprocessError) as exc:
        print(exc, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
