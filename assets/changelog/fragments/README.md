# Changelog fragments

A user-visible PR adds its changelog entries here as a fragment instead of
editing `../en.md` or `../nb.md`, so parallel PRs never conflict on the shared
files (#1166):

- `assets/changelog/fragments/<PR number>.en.md` — English entries
- `assets/changelog/fragments/<PR number>.nb.md` — Norwegian entries

Each file holds one or more bullet lines starting with `- ` (both `.en.md` and
`.nb.md` must be provided with matching bullet counts). A post-merge step on
`develop` (`scripts/github/post_merge.py`, run by `merge-gate.yml` on pushes to
`develop`) compiles every fragment at the top of the current day's section in
both shared changelogs, deletes the fragment files, and publishes a rolling
maintenance PR (`chore/post-merge-changelog-version`) targeting `develop`.
`README.md` is ignored; any other file must match `<PR number>.<lang>.md`
(checked in PR preflight by `scripts/ci/compile_changelog.py --check`).
