Hey there! Thanks for your interest in helping out with FoodSavr. We're building this in the open and love getting input from the community.

This is a pretty casual project, but to keep things organized and ensure quality, we have a few guidelines.

## The Golden Rule: Small, Focused, Issue-Driven Changes

**We don't accept pull requests that aren't linked to an existing issue.**

Before you write any code, please check the [Issues tab](https://github.com/JoachimTislov/foodsavr/issues) to see if there's a relevant ticket. If not, open one! This lets us discuss the proposed change, agree on the approach, and make sure it aligns with the project's goals before you spend time on it.

The best contributions are small, focused, and solve one problem at a time.

## Our Workflow

1.  **Find or Create an Issue:** This is your starting point.
2.  **Fork the Repo:** Get your own copy of the project.
3.  **Create a Branch:** `git switch -c feature/your-cool-idea` or `fix/that-annoying-bug`.
4.  **Write Code & Make Small Commits:** Do your thing!
5.  **Submit a Pull Request:** Link it to the issue you're solving.

## Local web

Run the app in Chrome against the emulators with `./foodsavr run chrome`. You need the CI-pinned Flutter SDK, the Firebase CLI, and Chrome. See [doc/local-web.md](doc/local-web.md).

## A Note on AI-Assisted Contributions

It's 2026, we know a lot of code is written with help from AI. That's awesome! We just ask that you stay in the driver's seat. To help us understand the context of your changes, the pull request template asks for:

*   **Model-Used:** exact model ID (e.g. `claude-opus-5-5`, `grok-4.6`) on agent PRs

Agent commits carry the `Agent-Session: <harness>:<id>` git trailer themselves (`./foodsavr setup hooks`), which identifies the session and harness, so the PR body repeats none of it. Human-only PRs declare `Agent-Session: none (human)` in the body.

The Summary and Evidence sections then say what changed and why it works.

## Style & Structure

Consistency is key. Before submitting, make sure your code vibes with the rest of the project. Check out these guides:

*   **Code Style:** We follow [Effective Dart](https://dart.dev/effective-dart) guidelines.
*   **Folder Structure:** Take a look at how the `lib/` directory is layered (`interfaces/`, `models/`, `repositories/`, `services/`, `views/`, `widgets/`), with feature-specific code under `features/`. We try to keep a clean separation between data, domain, and presentation layers.

