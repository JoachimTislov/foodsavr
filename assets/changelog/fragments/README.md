# Changelog fragments

A user-visible PR adds its changelog entries here as a fragment instead of
editing `../en.md` or `../nb.md`, so parallel PRs never conflict on the shared
files (#1166):

- `assets/changelog/fragments/<PR number>.en.md` — English entries
- `assets/changelog/fragments/<PR number>.nb.md` — Norwegian entries

Each file holds one or more bullet lines starting with `- `. A post-merge step
on `develop` (`scripts/github/post_merge.py`, run by `merge-gate.yml` on pushes
to `develop`) compiles every fragment at the top of the current day's section in
both shared changelogs and deletes the fragment files. Files whose name is not
`<PR number>.<lang>.md` (like this README) are ignored.
