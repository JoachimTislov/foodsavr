---
name: pr-resolve
description: Resolve a pull request's review threads by fixing, replying, and resolving each; all unresolved threads by default, or only those the input names. Use when asked to address PR review feedback or comments.
argument-hint: "PR number, optional thread ids, authors, or paths to limit to"
metadata:
  audience: agent
  chain: "pr-merge"
---

# PR resolve

1. Work on the PR's head branch in a worktree this session owns (`AGENTS.md`: one owner session per PR).
2. List threads with `pr-comments`; keep those the input names (ids, authors, paths), or all of them.
3. Per thread, oldest first: read the whole thread and the code it points at, then run `decision` on the ask.
   - **Consistent** or **unrecorded**: fix it (`flutter-standards` for Dart), commit with `commit` referencing the thread URL.
   - **Superseded** or no change is right: reply with the reason and its source.
   - **Conflicting**: reply with both sides and leave it open for the owner (`conflict` when the reviewer disagrees back).
4. Reply on the thread with the commit SHA or the reason, then resolve it:
   `gh api graphql -f query='mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{isResolved}}}' -F id=<thread-id>`.
   Resolve an outdated thread whose concern no longer applies with a one-line reply saying so.
5. Push (`./foodsavr work push`).

Done when every thread in scope is resolved, or open with a reply naming the decision it waits on.
