"""Interactive setup. Each step checks current state before offering a change."""

from collections.abc import Callable
from dataclasses import dataclass, replace
import json
import os
from pathlib import Path
import re
import shutil
import shlex
import subprocess
import sys
from tempfile import TemporaryDirectory
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from setupctl import (
    HARNESS_AUTH_SECRETS,
    load_instance_local,
    UPSTREAM_REPO,
    PROFILES,
    ROOT,
    TOPOLOGY_BRANCHES,
    ensure_branches,
    fork_repository,
    is_unattended_agent_env,
    probe_environment,
    scaffold_local,
    save_instance_local,
    verify_profile,
)

sys.path.insert(0, str(ROOT / "scripts"))
from firebase_options import defines_path, fingerprint, regenerate  # noqa: E402
import instance_local  # noqa: E402

sys.path.insert(0, str(ROOT / "scripts/infra"))
from bootstrap_support import local_state_path  # noqa: E402

PROJECT_ID = re.compile(r"[a-z][a-z0-9-]{4,28}[a-z0-9]")
CONSOLE = "https://console.firebase.google.com/project"

@dataclass
class Step:
    title: str
    ready: bool
    action: Callable[[], bool] | None = None
    next_action: str = ""


def choose(question, options, default):
    while True:
        answer = input(f"{question} ({'/'.join(options)}) [{default}]: ").strip()
        if answer in options or not answer:
            return answer or default


def confirm(question):
    return choose(question, ("y", "n"), "n") == "y"


def run(*args, env=None, quiet=False):
    output = subprocess.DEVNULL if quiet else None
    try:
        return subprocess.run(args, cwd=ROOT, env=env, stdout=output, stderr=output).returncode
    except OSError:
        return 1


def process(step, listing, verify=None):
    if listing:
        if not step.ready:
            print(step.title)
        return True
    if step.ready:
        print(f"{step.title} ready.", flush=True)
        return True
    if step.action is not None and step.action() and (verify is None or verify()):
        print(f"{step.title} ready.", flush=True)
        return True
    print(f"{step.title} pending. {step.next_action or 'Run make setup to resume.'}", file=sys.stderr)
    return False


from facebook_provider import (  # noqa: E402
    identity_toolkit_token,
    load_env_file,
    load_facebook_credentials,
)


def levels(*args, manifest):
    try:
        return subprocess.run(
            ["dart", "run", "bin/levels.dart", *args, "--manifest", manifest],
            cwd=ROOT / "packages/foodsavr_deploy", capture_output=True, text=True, timeout=60,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None


def manifest_environments(manifest):
    """Environments declared in the manifest, as `levels environments --json` lists them."""
    result = levels("environments", "--json", manifest=manifest)
    if result is None or result.returncode:
        return []
    try:
        environments = json.loads(result.stdout)
    except ValueError:
        return []
    return environments if isinstance(environments, list) else []


def primary_environment(environments, requested=""):
    """The environment local builds target (.agents/state/firebase.defines.json): test when declared."""
    if requested:
        return requested
    names = {e.get("name") for e in environments if not e.get("emulator")}
    return "test" if "test" in names else "production"


def levels_env(env):
    """`levels env` values of `env["ENV"]` in `env["MANIFEST"]`, or None."""
    try:
        result = subprocess.run(
            ["dart", "run", "bin/levels.dart", "env", "--manifest", env["MANIFEST"],
             "--env", env.get("ENV", "production"), "--format", "dotenv"],
            cwd=ROOT / "packages/foodsavr_deploy", capture_output=True, text=True, timeout=60,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if result.returncode:
        return None
    try:
        return {
            key: shlex.split(value)[0] for line in result.stdout.splitlines() if "=" in line
            for key, value in [line.split("=", 1)]
        }
    except (IndexError, ValueError):
        return None


def firebase_identity(env, values=None):
    values = levels_env(env) if values is None else values
    if values is None:
        return "", ""
    project = values.get("PROJECT_ID", "")
    repo = values.get("GITHUB_REPOSITORY", "")
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]+", project):
        return "", ""
    if repo.casefold() != env["GITHUB_REPOSITORY"].casefold():
        return "", ""
    return project, values.get("WEB_APP_ID", "")


def identity_toolkit_get(project, account, suffix):
    if not project:
        return None
    token = identity_toolkit_token(account)
    if not token:
        return None
    url = f"https://identitytoolkit.googleapis.com/admin/v2/projects/{project}/{suffix}"
    request = Request(url, headers={"Authorization": f"Bearer {token}", "x-goog-user-project": project})
    try:
        with urlopen(request, timeout=20) as response:
            return json.load(response)
    except (OSError, URLError, ValueError):
        return None


def anonymous_enabled(project, account):
    data = identity_toolkit_get(project, account, "config")
    return isinstance(data, dict) and data.get("signIn", {}).get("anonymous", {}).get("enabled") is True


def facebook_enabled(project, account):
    data = identity_toolkit_get(project, account, "defaultSupportedIdpConfigs/facebook.com")
    return isinstance(data, dict) and data.get("enabled") is True


def published_project(variables, environment):
    """Firebase project of `environment` in the DEPLOY_INSTANCE overlay published to CI; "" when absent."""
    try:
        overlay = json.loads((variables or {}).get("DEPLOY_INSTANCE") or "{}")
    except ValueError:
        return ""
    env = (overlay.get("environments") or {}).get(environment) if isinstance(overlay, dict) else None
    firebase = env.get("firebase") if isinstance(env, dict) else None
    return str(firebase.get("projectId") or "") if isinstance(firebase, dict) else ""


def firebase_json(*args):
    """Result of a Firebase CLI command with your login, or None."""
    try:
        response = subprocess.run(
            ["firebase", *args, "--non-interactive", "--json"], cwd=ROOT,
            capture_output=True, text=True, timeout=120,
        )
        data = json.loads(response.stdout)
    except (OSError, subprocess.TimeoutExpired, ValueError):
        return None
    return data.get("result") if response.returncode == 0 and isinstance(data, dict) else None


def firebase_project_exists(project):
    projects = firebase_json("projects:list")
    return isinstance(projects, list) and any(p.get("projectId") == project for p in projects)


def firebase_web_app(project):
    apps = firebase_json("apps:list", "WEB", "--project", project)
    if isinstance(apps, list) and apps:
        return apps[0].get("appId", "")
    return ""


def default_site_exists(project):
    result = firebase_json("hosting:sites:list", "--project", project)
    sites = result.get("sites", []) if isinstance(result, dict) else []
    return any(site.get("name", "").endswith(f"/sites/{project}") for site in sites)


def channel_sites(project, channels):
    """Hosting site per release channel: the first (integration) channel serves the
    project's default site, later ones `<project>-<channel>`."""
    return {channel: project if index == 0 else f"{project}-{channel}" for index, channel in enumerate(channels)}


def record_identity(environment, project, web_app, repo, channels=()):
    """Record an environment's Firebase identity in the instance overlay
    (`deployInstance` in .agents/instance.local.json), never in tracked files.
    Returns False when the same identity is already recorded."""
    overlay = load_instance_local().get("deployInstance")
    overlay = overlay if isinstance(overlay, dict) else {}
    envs = overlay.get("environments") if isinstance(overlay.get("environments"), dict) else {}
    entry = {"provisioned": True, "firebase": {"projectId": project, "webAppId": web_app, "siteId": project}}
    if channels:
        entry["channels"] = channel_sites(project, channels)
    identity = overlay.get("identity") if isinstance(overlay.get("identity"), dict) else {}
    if envs.get(environment) == entry and identity.get("githubRepository") == repo:
        return False
    save_instance_local({"deployInstance": {
        **overlay,
        "identity": {**identity, "githubRepository": repo},
        "environments": {**envs, environment: entry},
    }})
    return True


def configure_app(repo, role):
    mode = choose("GitHub App setup", ("browser", "existing", "later"), "browser")
    if mode == "later":
        return False
    command = ["scripts/human/github/create-agent-app.sh", "--role", role, "--repo", repo]
    if mode == "existing":
        command.append("--manual-url")
    return run(*command) == 0


def configure_harness(repo):
    helpers = {
        "claude": "scripts/human/agents/login-claude-runner.sh",
        "codex": "scripts/human/agents/sync-codex-runner.sh",
        "antigravity": "scripts/human/agents/sync-antigravity-runner.sh",
    }
    choice = choose("Select a CI runner login", (*helpers, "gemini", "later"), "later")
    if choice in helpers:
        return run(helpers[choice], env={**os.environ, "GH_REPO": repo}) == 0
    return choice == "gemini" and run(
        "python3", "scripts/secrets/rotate.py", "--repo", repo, "--yes", "GEMINI_API_KEY"
    ) == 0


def terraform_step(title, script, env, listing, prerequisites):
    if not prerequisites:
        return process(Step(title, False), listing)
    with TemporaryDirectory(prefix="foodsavr-setup-") as directory:
        plan = str(Path(directory) / "review.tfplan")
        plan_env = {**env, "PLAN_OUT": plan, "TF_DETAILED_EXITCODE": "1"}
        cloud = script.endswith("/apply.sh")
        settings_url = (
            "https://console.cloud.google.com/iam-admin/iam" if cloud
            else f"https://github.com/{env.get('GITHUB_REPOSITORY', '')}/settings"
        )
        next_action = f"Check access at {settings_url} and resume setup."
        result = run(script, "plan", env=plan_env, quiet=True)
        if result not in (0, 2):
            return process(Step(title, False, next_action=next_action), listing)
        if result == 0 and cloud:
            # Publishing outputs can be interrupted after cloud resources are ready.
            result = 0 if env.get("SETUP_GCP_OUTPUTS_READY") == "1" else 2

        def apply():
            if not confirm(f"{title} has pending changes. Review the plan now?"):
                return False
            if run(script, "show", env={**env, "PLAN_FILE": plan}):
                return False
            if not confirm(f"Apply the reviewed {title} plan?"):
                return False
            if run(script, "apply", env={**env, "PLAN_FILE": plan}, quiet=True):
                return False
            return run(script, "plan", env=plan_env, quiet=True) == 0

        return process(Step(title, result == 0, apply, next_action), listing)


def load_menu():
    path = ROOT / "scripts/human"
    if not (path / "menu.toml").is_file():
        return None, None
    sys.path.insert(0, str(path))
    import humanctl

    return humanctl, humanctl.load_registry()


def run_bypass(menu, entries, topology, repo):
    by_number = {str(number): entry for number, entry in enumerate(entries, start=1)}
    for number, entry in by_number.items():
        print(f"  {number}  {entry.title}")
    choice = choose("Select an operation", (*by_number, "back"), "back")
    if choice == "back":
        return None
    entry = by_number[choice]
    channels = tuple(TOPOLOGY_BRANCHES[topology][1:])
    if any(variable.name == "CHANNEL" for variable in entry.vars):
        if not channels:
            print("This topology has no promotion channels.")
            return 1
        entry = replace(entry, vars=tuple(
            replace(variable, choices=channels) if variable.name == "CHANNEL" else variable
            for variable in entry.vars
        ))
    values = menu.collect(entry)
    if values is None:
        return 1
    if not all(re.fullmatch(r"[-A-Za-z0-9 ./:@_+=%,~]*", value) for value in values.values()):
        print("Use plain input without shell syntax.")
        return 1
    if not confirm(f"{entry.title}. {'Preview now?' if entry.apply_assign else 'Run now?'}"):
        return 0
    preview = entry.dry_assign or (entry.apply_assign.partition("=")[0] + "=" if entry.apply_assign else "")
    env = {**os.environ, "RELEASE_TOPOLOGY": topology}
    if repo:
        env.update(GH_REPO=repo, GITHUB_REPOSITORY=repo)
    result = run(*menu.command(entry, values, tuple(preview.split())), env=env)
    if result == 0 and entry.apply_assign and confirm("Apply the operation?"):
        result = run(*menu.command(entry, values, tuple(entry.apply_assign.split())), env=env)
    return result


def run_wizard(args):
    listing = args.list
    if not listing and (
        is_unattended_agent_env() or not sys.stdin.isatty() or not sys.stdout.isatty()
    ):
        print("Open a terminal to run make setup. Use make setup LIST=1 to see remaining steps.")
        return 2
    try:
        menu, registry = load_menu()
        if not listing and registry:
            entries = [item for item in menu.all_entries(registry) if item.target not in {"setup", "human"}]
            if entries and choose("FoodSavr", ("setup", "operations"), "setup") == "operations":
                state = probe_environment(repo=args.repo)
                github = state["github"]
                topology = github["variables"].get("RELEASE_TOPOLOGY") or state["local_config"].get("release_topology")
                result = run_bypass(
                    menu, entries, topology if topology in TOPOLOGY_BRANCHES else "single", github["target_repo"],
                )
                if result is not None:
                    return result
        return setup(args, listing, getattr(registry, "setup_steps", ()))
    except (EOFError, KeyboardInterrupt):
        print("\nSetup paused. Run make setup to resume.", file=sys.stderr)
        return 1


def setup(args, listing, ordered_steps=()):
    initial = probe_environment(repo=args.repo, offline=True)
    config = initial["local_config"]
    profile = args.profile or config.get("profile")
    if listing and profile not in PROFILES:
        print("Choose a setup profile")
        profile = "local-dev"
    elif not listing and args.profile is None:
        print("Choose local development, GitHub automation, or GitHub and Firebase.")
        profile = choose("Setup profile", PROFILES, profile if profile in PROFILES else "local-dev")
        if config.get("profile") != profile:
            save_instance_local({"profile": profile})
    wizard = Setup(args.repo, profile, initial, listing)
    return wizard.execute(ordered_steps)


class Setup:
    def __init__(self, repo, profile, initial, listing):
        self.repo = repo
        self.profile = profile
        self.config = initial["local_config"]
        self.listing = listing
        self.cloud = profile != "local-dev"
        self.firebase = profile == "full-cloud"
        self.state = initial if not self.cloud else self.probe()
        self.repo = self.state["github"]["target_repo"]
        self.topology = "single"
        self.env = None
        self.environments = []
        self.production_created = False
        self.project = ""
        self.web_app = ""

    def probe(self):
        return probe_environment(repo=self.repo, offline=not self.cloud)

    def refresh(self, check):
        self.state = self.probe()
        return check(self.github)

    @property
    def github(self):
        return self.state["github"]

    @property
    def tools(self):
        return self.state["tools"]

    def step(self, title, ready, action=None, next_action="", verify=None):
        return process(Step(title, ready, action, next_action), self.listing, verify)

    def execute(self, ordered_steps):
        steps = {
            "prerequisites": self.prerequisites,
            "github-login": self.github_login,
            "repository": self.repository,
            "release-topology": self.release_topology,
            "local-files": self.local_files,
            "release-branches": self.release_branches,
            "agent-app": lambda: self.github_app("agent", "AGENT_APP"),
            "release-gate-app": lambda: self.github_app("release-gate", "RELEASE_GATE_APP"),
            "runner-login": self.runner_login,
            "cloud-login": self.cloud_login,
            "firebase-project": self.firebase_project,
            "firebase-app-config": self.firebase_app_config,
            "github-infrastructure": self.github_infrastructure,
            "firebase-infrastructure": self.firebase_infrastructure,
            "anonymous-sign-in": self.anonymous_sign_in,
            "facebook-sign-in": self.facebook_sign_in,
            "social-sign-in": self.social_sign_in,
            "web-monitoring": self.web_monitoring,
            "session-archive": self.session_archive,
            "fork-actions": self.fork_actions,
            "health": self.health,
        }
        if ordered_steps and (len(ordered_steps) != len(steps) or set(ordered_steps) != set(steps)):
            raise ValueError("The setup steps in scripts/human/menu.toml are incomplete.")
        return 0 if all(steps[name]() for name in (ordered_steps or steps)) else 1

    def prerequisites(self):
        tools = [("flutter", "https://docs.flutter.dev/install")]
        if not self.cloud:
            tools.append(("uv", "https://docs.astral.sh/uv/getting-started/installation/"))
        if self.cloud:
            tools.extend([("gh", "https://cli.github.com"), ("terraform", "https://developer.hashicorp.com/terraform/install")])
        if self.firebase:
            tools.append(("gcloud", "https://cloud.google.com/sdk/docs/install"))
        return all(
            self.step(f"Install {tool}", False, next_action=f"Open {url}.")
            for tool, url in tools if not self.tools[tool]
        )

    def github_login(self):
        def ready(info):
            return info["authenticated"]

        return not self.cloud or self.step(
            "GitHub sign-in", ready(self.github), lambda: run("gh", "auth", "login", "--web") == 0,
            "Sign in at https://github.com/login/device and resume setup.", lambda: self.refresh(ready),
        )

    def repository(self):
        if not self.cloud:
            return True

        def fork():
            if not confirm(f"Create a fork of {self.repo} for your GitHub automation?"):
                return False
            self.repo = fork_repository(upstream=self.repo)["fork"]
            return True

        if self.github["needs_fork"] and not self.step(
            "Repository fork", False, fork, verify=lambda: self.refresh(lambda info: info["is_admin"]),
        ):
            return False
        return self.step(
            "GitHub configuration access", self.github["config_readable"],
            next_action=f"Check Actions access at https://github.com/{self.repo}/settings/actions.",
        )

    def release_topology(self):
        if not self.cloud:
            return True
        selected = self.github["variables"].get("RELEASE_TOPOLOGY")
        if not selected and self.config.get("profile") != "local-dev":
            selected = self.config.get("release_topology")
        if selected not in TOPOLOGY_BRANCHES:
            default = "full-channels" if self.repo and self.repo.casefold() == UPSTREAM_REPO.casefold() else "single"
            if self.listing:
                print("Choose release channels")
                selected = default
            else:
                for name, branches in TOPOLOGY_BRANCHES.items():
                    print(f"  {name}  {', '.join(branches)}")
                selected = choose("Release channels", tuple(TOPOLOGY_BRANCHES), default)
        self.topology = selected
        return True

    def local_files(self):
        def scaffold():
            return scaffold_local(profile=self.profile, topology=self.topology, repo=self.repo)["hooks_configured"]

        ready = (
            all(self.state["local_files"].values())
            and self.config.get("profile") == self.profile
            and self.config.get("release_topology") == self.topology
            and self.config.get("repo") == self.repo
        )
        if not self.cloud:
            ready = ready and run("make", "-s", "knowledge-check", quiet=True) == 0
        title = "Local development files" if self.cloud else "Local development files and Repowise"
        return self.step(title, ready, scaffold)

    def branch_refs_ready(self, info):
        return set(TOPOLOGY_BRANCHES[self.topology]) <= set(info["branches"])

    def release_branches(self):
        missing = [b for b in TOPOLOGY_BRANCHES[self.topology] if b not in set(self.github.get("branches", []))]

        def create():
            if not self.repo:
                return False
            print(f"Missing release channels ({self.topology}) on {self.repo}: {', '.join(missing)}")
            if not confirm(f"Create missing release channels ({', '.join(missing)})?"):
                return False
            try:
                ensure_branches(repo=self.repo, topology=self.topology, default_branch=TOPOLOGY_BRANCHES[self.topology][0])
            except (PermissionError, RuntimeError, ValueError) as exc:
                print(exc, file=sys.stderr)
                return False
            return True

        return not self.cloud or self.step(
            "Release channels", not missing, create,
            verify=lambda: self.refresh(self.branch_refs_ready),
        )

    def github_app(self, role, prefix):
        def has_id(info):
            return str(info["variables"].get(f"{prefix}_ID", "")).isdecimal()

        def configure():
            info = self.github
            if f"{prefix}_PRIVATE_KEY" not in info["secret_names"] or not (
                has_id(info) or f"{prefix}_ID" in info["secret_names"]
            ):
                return configure_app(self.repo, role)
            print("Open the existing App at https://github.com/settings/apps.")
            variables = {}
            if not has_id(info):
                app_id = input("App ID: ").strip()
                if not app_id.isdecimal():
                    return False
                variables[f"{prefix}_ID"] = app_id
            if role == "agent" and not info["variables"].get("AGENT_APP_SLUG"):
                slug = input("App URL name: ").strip()
                if not re.fullmatch(r"[a-zA-Z0-9-]+", slug):
                    return False
                variables["AGENT_APP_SLUG"] = slug
            return all(run(
                "gh", "variable", "set", name, "--repo", self.repo, "--body", value, quiet=True,
            ) == 0 for name, value in variables.items())

        def ready(info):
            return (
                f"{prefix}_PRIVATE_KEY" in info["secret_names"] and has_id(info)
                and (role != "agent" or bool(info["variables"].get("AGENT_APP_SLUG")))
            )

        return not self.cloud or self.step(
            f"GitHub {role} App", ready(self.github), configure,
            f"Check App credentials and installation at https://github.com/{self.repo}/settings/installations.",
            lambda: self.refresh(ready),
        )

    def runner_login(self):
        def ready(info):
            return bool(set(HARNESS_AUTH_SECRETS) & set(info["secret_names"]))

        return not self.cloud or self.step(
            "CI runner login", ready(self.github), lambda: configure_harness(self.repo),
            verify=lambda: self.refresh(ready),
        )

    def deployment_env(self):
        return {
            **os.environ,
            "GITHUB_REPOSITORY": self.repo or "",
            "GH_REPO": self.repo or "",
            "RELEASE_TOPOLOGY": self.topology,
            "AGENT_APP_ID": self.github["variables"].get("AGENT_APP_ID", ""),
            "RELEASE_GATE_APP_ID": self.github["variables"].get("RELEASE_GATE_APP_ID", ""),
        }

    def github_infrastructure(self):
        if not self.cloud:
            return True
        available = self.github["config_readable"] and self.tools["terraform"] and self.branch_refs_ready(self.github)
        return terraform_step(
            "GitHub configuration", "scripts/infra/apply-github.sh", self.deployment_env(), self.listing, available,
        )

    def cloud_authenticated(self):
        return self.tools["gcloud"] and run("gcloud", "auth", "print-access-token", quiet=True) == 0

    def cloud_login(self):
        return not self.firebase or self.step(
            "Google Cloud sign-in", self.cloud_authenticated(), lambda: run("gcloud", "auth", "login") == 0,
            "Check your account at https://console.cloud.google.com/.", self.cloud_authenticated,
        )

    def firebase_project(self):
        if not self.firebase:
            return True
        self.env = self.deployment_env()
        # The tracked manifest is instance-neutral; this clone's identities live in
        # the overlay (record_identity), so forks use it as is.
        manifest = self.env.get("MANIFEST") or self.config.get("manifest")
        self.env["MANIFEST"] = str(Path(manifest or ROOT / "deploy/instance.yaml").resolve())
        self.environments = manifest_environments(self.env["MANIFEST"]) if self.tools["dart"] else []
        self.env["ENV"] = primary_environment(self.environments, os.environ.get("ENV", ""))
        if self.tools["dart"]:
            self.project, self.web_app = firebase_identity(self.env)

        def record():
            """Record an existing Firebase project for the primary environment."""
            if not shutil.which("firebase"):
                print("Install the Firebase CLI at https://firebase.google.com/docs/cli.")
                return False
            name = self.env["ENV"]
            project = input(f"Existing Firebase project ID for {name}: ").strip()
            if not PROJECT_ID.fullmatch(project) or not firebase_project_exists(project):
                print("Use the ID of a Firebase project your login can access (firebase projects:list).")
                return False
            web_app = firebase_web_app(project)
            if not web_app:
                print(f"Add a web app at {CONSOLE}/{project}/settings/general and resume setup.")
                return False
            record_identity(name, project, web_app, self.repo or "", (self.declared(name) or {}).get("channels") or ())
            self.environments = manifest_environments(self.env["MANIFEST"])
            self.project, self.web_app = firebase_identity(self.env)
            return bool(self.project and self.web_app)

        return self.step(
            "Firebase project", bool(self.project and self.web_app), record,
            next_action="Record the Firebase project of this environment (make setup).",
        ) and self.production_project()

    def declared(self, name):
        return next((e for e in self.environments if e.get("name") == name), None)

    def production_project(self):
        """Create the separate production project when the manifest declares it unprovisioned."""
        production = self.declared("production")
        if self.env["ENV"] == "production" or production is None or production.get("provisioned", True):
            return True
        firebase_cli = "https://firebase.google.com/docs/cli"

        def provision():
            if not shutil.which("firebase"):
                print(f"Install the Firebase CLI at {firebase_cli}.")
                return False
            saved = load_instance_local().get("production_project", "")
            default = saved or f"{(self.repo or 'foodsavr').rsplit('/', 1)[-1].lower()}-prod"
            project = input(f"Production Firebase project ID [{default}]: ").strip() or default
            if not PROJECT_ID.fullmatch(project) or project == self.project:
                print("Use a new lower-case project ID of 6 to 30 letters, digits or dashes.")
                return False
            save_instance_local({"production_project": project})
            if not firebase_project_exists(project):
                if not confirm(f"Create the Firebase project {project} with your Firebase login?"):
                    return False
                if run("firebase", "projects:create", project, "--display-name", "FoodSavr") or (
                    not firebase_project_exists(project)
                ):
                    print("Create it at https://console.firebase.google.com/ and resume setup.")
                    return False
            web_app = firebase_web_app(project)
            if not web_app:
                if not confirm(f"Register the FoodSavr web app in {project}?"):
                    return False
                created = firebase_json("apps:create", "WEB", "FoodSavr web", "--project", project)
                web_app = created.get("appId", "") if isinstance(created, dict) else ""
                if not web_app:
                    print(f"Add a web app at {CONSOLE}/{project}/settings/general and resume setup.")
                    return False
            if not default_site_exists(project) and run(
                "firebase", "hosting:sites:create", project, "--project", project,
            ):
                print(f"Open Hosting at {CONSOLE}/{project}/hosting and resume setup.")
                return False
            record_identity("production", project, web_app, self.repo or "",
                            (self.declared("production") or {}).get("channels") or ())
            self.production_created = True
            print(f"Created production project {project} (recorded in the local instance overlay). Next steps:")
            print("  1. Run make setup again: the GitHub configuration step publishes the overlay as DEPLOY_INSTANCE.")
            print("  2. After the PR is merged, verify the legal texts and account deletion.")
            print("  3. Run make setup again to apply the production configuration (Firestore, rules, sign-in).")
            return True

        def verify():
            self.environments = manifest_environments(self.env["MANIFEST"])
            return bool(firebase_identity({**self.env, "ENV": "production"})[0])

        return self.step(
            "Production Firebase project", False, provision,
            "Create it at https://console.firebase.google.com/ and resume setup.", verify,
        )

    def firebase_infrastructure(self):
        if not self.firebase:
            return True
        available = self.tools["terraform"] and self.cloud_authenticated()
        primary = self.env.get("ENV", "production")
        if not self.terraform_state(primary):
            return False
        # Every production apply passes the merged-manifest gate, also when
        # production is the selected environment.
        names = [] if primary == "production" and not self.production_apply_allowed() else [primary]
        if primary != "production" and self.production_apply_allowed():
            names.append("production")
        return all(self.environment_infrastructure(name, available) for name in names)

    def production_apply_allowed(self):
        """Apply production only once its identity is published to CI, never in the run that created it."""
        production = self.declared("production")
        if production is None or not production.get("provisioned", True):
            return False
        if self.production_created:
            print("Skipping the production configuration: this run created the production project. "
                  "Verify the legal texts and account deletion, then run make setup again.")
            return False
        published = published_project(self.github["variables"], "production")
        local = firebase_identity({**self.env, "ENV": "production"})[0]
        if not published or published != local:
            print(f"Skipping the production configuration: production project {local or '(none)'} is not "
                  "published in DEPLOY_INSTANCE. Run the GitHub configuration step, verify the legal texts "
                  "and account deletion, then run make setup again.")
            return False
        return True

    def environment_infrastructure(self, name, available):
        suffix = "" if name == "production" else f"_{name.upper()}"
        env = {**self.env, "ENV": name}
        env["SETUP_GCP_OUTPUTS_READY"] = str(int(all(
            self.github["variables"].get(f"{variable}{suffix}") for variable in (
                "GCP_WORKLOAD_IDENTITY_PROVIDER", "GCP_DEPLOY_SERVICE_ACCOUNT",
                "GCP_TELEMETRY_SERVICE_ACCOUNT", "RECAPTCHA_ENTERPRISE_SITE_KEY",
            )
        )))
        title = "Firebase configuration" if name == "production" else f"Firebase configuration ({name})"
        return terraform_step(title, "scripts/infra/apply.sh", env, self.listing, available)

    def terraform_state(self, name):
        """Keep local state when the project moves from `production` to another environment."""
        if name == "production" or not self.project or not self.repo:
            return True
        try:
            legacy = local_state_path(self.repo, f"gcp-{self.project}-production")
            current = local_state_path(self.repo, f"gcp-{self.project}-{name}")
        except ValueError:
            return True
        if not legacy.is_file():
            return True
        if current.is_file():
            return self.step(
                f"Terraform state ({name})", False,
                next_action=f"Both {legacy} and {current} exist; keep the newer one and resume setup.",
            )

        def move():
            if not confirm(f"Move the Terraform state of {self.project} from production to {name}?"):
                return False
            current.parent.mkdir(parents=True, exist_ok=True)
            legacy.replace(current)
            return True

        return self.step(f"Terraform state ({name})", False, move, verify=current.is_file)

    def anonymous_sign_in(self):
        if not self.firebase:
            return True
        account = self.env.get("GCLOUD_ACCOUNT") if self.env else None
        url = f"https://console.firebase.google.com/project/{self.project}/authentication/providers" if self.project else (
            "https://console.firebase.google.com/"
        )

        def ready():
            return anonymous_enabled(self.project, account)

        def enable():
            # scripts/infra/firebase_config.py (run by the infrastructure apply) owns the switch.
            if confirm("Enable Email/Password and Anonymous sign-in now?") and run(
                "python3", "scripts/infra/firebase_config.py", "apply",
                env={**os.environ, **(self.env or {}), "ENV": (self.env or {}).get("ENV", "production")},
            ) == 0:
                return True
            print(f"Enable Anonymous at {url}.")
            return confirm("Verify Firebase sign-in now?")

        return self.step("Anonymous sign-in", ready(), enable, f"Open {url}.", ready)

    def facebook_sign_in(self):
        if not self.firebase:
            return True
        account = self.env.get("GCLOUD_ACCOUNT") if self.env else None
        url = f"https://console.firebase.google.com/project/{self.project}/authentication/providers" if self.project else (
            "https://console.firebase.google.com/"
        )

        def creds():
            return load_facebook_credentials(ROOT)

        def ready():
            return facebook_enabled(self.project, account)

        def enable():
            app_id, app_secret = creds()
            missing = [
                name for name, value in (("FACEBOOK_APP_ID", app_id), ("FACEBOOK_APP_SECRET", app_secret))
                if not value
            ]
            if missing:
                if confirm("Store Meta app credentials to enable Facebook sign-in?"):
                    command = ["python3", "scripts/secrets/rotate.py"]
                    if self.repo:
                        command.extend(["--repo", self.repo, "--yes"])
                    command.extend(missing)
                    run(*command)
                    app_id, app_secret = creds()
            elif not confirm("Enable Facebook sign-in in Firebase Auth?"):
                return False
            # Terraform owns the provider (infra/terraform/gcp/auth.tf).
            if app_id and app_secret and self.firebase_infrastructure():
                return True
            print(f"Enable Facebook at {url}.")
            return confirm("Verify Facebook sign-in now?")

        return self.step("Facebook sign-in", ready(), enable, f"Open {url}.", ready)

    def firebase_app_config(self):
        if not self.firebase:
            return True

        # Local builds read the environment's client options from the gitignored
        # defines file (lib/firebase_options.dart tracks no project ids); this
        # step writes it when it is missing or no longer matches the manifest.
        path = defines_path()
        # The local defines target the default environment (test when
        # declared), even when setup runs with ENV=production.
        default = primary_environment(self.environments)
        project, web_app = (
            (self.project, self.web_app) if default == self.env.get("ENV")
            else firebase_identity({**self.env, "ENV": default})
        )
        url = f"https://console.firebase.google.com/project/{project}/settings/general"

        def ready():
            return bool(project and web_app and fingerprint(path, project, web_app))

        def repair():
            if not confirm(f"Write {path} from Firebase?"):
                return False
            if not shutil.which("firebase"):
                print("Install the Firebase CLI at https://firebase.google.com/docs/cli.")
                return False
            try:
                regenerate(path, project, web_app)
            except ValueError as error:
                if "Sign in to the Firebase CLI" not in str(error):
                    print(str(error), file=sys.stderr)
                    return False
                if not confirm("Sign in to Firebase in your browser?") or run("firebase", "login", "--reauth"):
                    return False
                try:
                    regenerate(path, project, web_app)
                except ValueError as retry_error:
                    print(str(retry_error), file=sys.stderr)
                    return False
            if not ready():
                return False
            print(f"Wrote {path}; make run-* and make build-* pass it to Flutter.")
            return True

        return self.step("Firebase app configuration", ready(), repair, f"Check registered apps at {url}.", ready)

    def social_sign_in(self):
        """Google and Facebook sign-in: SHA fingerprints and Meta URLs (social_auth.sh), providers (Terraform)."""
        if not self.firebase:
            return True
        script = "scripts/setup/social_auth.sh"

        def ready():
            return run(script, "--check", env={**os.environ, "FIREBASE_PROJECT": self.project}, quiet=True) == 0

        # social_auth.sh writes google-services.json (the Google web client id);
        # the infrastructure apply then configures the providers.
        return self.optional_step(
            "social-sign-in", "Social sign-in", "Configure Google and Facebook sign-in now?", ready,
            lambda: run(script, env={**os.environ, "FIREBASE_PROJECT": self.project}) in (0, 1)
            and self.firebase_infrastructure() and ready(),
            "Run scripts/human/meta/create-app-credentials.sh and "
            "scripts/human/google/create-web-client-secret.sh, then make setup.",
        )

    def web_monitoring(self):
        """Monitoring variables (MONITOR_TARGET_URL and the healing loop) in GitHub."""
        if not self.cloud:
            return True
        script = "scripts/setup/monitoring.sh"

        def ready():
            # Without a terminal the script only audits.
            try:
                return subprocess.run([script], cwd=ROOT, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                      stderr=subprocess.DEVNULL).returncode == 0
            except OSError:
                return False

        return self.optional_step(
            "web-monitoring", "Web monitoring", "Configure web monitoring and the healing loop now?", ready,
            lambda: run(script) == 0, "Run make setup again.",
        )

    def optional_step(self, key, title, question, ready, action, next_action):
        """A step the owner may decline: the choice is recorded so it never blocks later steps.

        Resume a declined step with its own target (make social-auth-setup, make monitoring)
        or by removing it from `declinedSteps` in .agents/instance.local.json.
        """
        declined = list(load_instance_local().get("declinedSteps") or [])
        if key in declined:
            return True
        skipped = False

        def act():
            nonlocal skipped
            if not confirm(question):
                save_instance_local({"declinedSteps": sorted({*declined, key})})
                print(f"{title} skipped; recorded in declinedSteps in {instance_local.path(ROOT)}.")
                skipped = True
                return True
            return action()

        return self.step(title, ready(), act, next_action, lambda: skipped or ready())

    def session_archive(self):
        """Agent session transcripts in Cloud Storage, in a dedicated billed project (optional)."""
        if not self.firebase:
            return True
        section = load_instance_local().get("sessionArchive") or {}
        if section.get("enabled") is False and not os.environ.get("AGENT_SESSION_PROJECT"):
            return True
        agentctl = "scripts/agents/agentctl"

        def ready():
            return bool(section.get("project") or os.environ.get("AGENT_SESSION_PROJECT")) and run(
                agentctl, "sessions", "provision-archive", "--check", quiet=True,
            ) == 0

        def provision():
            nonlocal section
            if not (section.get("project") or os.environ.get("AGENT_SESSION_PROJECT")):
                if not confirm("Archive agent session transcripts in Cloud Storage (needs a billed project)?"):
                    section = {"enabled": False}
                    save_instance_local({"sessionArchive": section})
                    return True
                project = input("Archive project ID (created when missing, e.g. <name>-agents): ").strip()
                if not PROJECT_ID.fullmatch(project):
                    print("Use 6-30 lowercase letters, digits and hyphens.")
                    return False
                run("gcloud", "billing", "accounts", "list")
                billing = input("Billing account ID to link: ").strip()
                if not billing:
                    return False
                section = {"project": project, "billingAccount": billing}
                save_instance_local({"sessionArchive": section})
            return run(agentctl, "sessions", "provision-archive", "--apply", "--link-billing") == 0

        if not self.step("Session archive", ready(), provision, "Run make setup again.",
                         lambda: section.get("enabled") is False or ready()):
            return False
        if self.listing or section.get("enabled") is False:
            return True
        # Idempotent: uploads only sessions without an archived transcript, so it
        # also retries earlier failures; a failed upload keeps setup pending.
        if run(agentctl, "sessions", "archive", "--all") != 0:
            print("Session archive backfill pending. Run make setup to retry.", file=sys.stderr)
            return False
        return True

    def health(self):
        """Last step: the declared end state (scripts/setup/health.toml), the same report as make setup-verify."""
        if not self.cloud:
            return True
        report = verify_profile(probe_environment(repo=self.repo), profile=self.profile, live=True)
        missing = [check for check in report["checks"] if not check["ok"]]
        if not self.listing:
            for check in missing:
                print(f"  {check['name']}: {check['detail']}\n    Fix: {check['remediation']}")
            for note in report["notes"]:
                print(f"  Note: {note}")
        return self.step("Platform health", not missing, None, "Run the fixes above, then make setup again.")

    def fork_actions(self):
        if not self.cloud or not self.github["is_fork"]:
            return True
        permissions = ["gh", "api", f"repos/{self.repo}/actions/permissions"]

        def ready():
            return run(*permissions, "--jq", 'if .enabled then true else error("disabled") end', quiet=True) == 0

        return self.step(
            "GitHub Actions", ready(),
            lambda: confirm("Enable GitHub Actions now?") and run(
                *permissions, "-X", "PUT", "-F", "enabled=true", quiet=True,
            ) == 0,
            f"Open https://github.com/{self.repo}/settings/actions.", ready,
        )
