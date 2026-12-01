---
name: pr-comments
description: List a pull request's open feedback: unresolved review threads, review summaries, and conversation comments. Use when asked what is left on a PR, before resolving comments, or to check a PR's review state.
argument-hint: "PR number (default: the current branch's PR)"
metadata:
  audience: agent
  chain: "pr-resolve, pr-merge, feedback"
---

# PR comments

Read-only.

1. Resolve the PR: `gh pr view [<number>] --json number,url,headRefName,reviewDecision,reviews,comments`.
2. Unresolved threads:

   ```sh
   gh api graphql -F owner='{owner}' -F repo='{repo}' -F number=<PR> -f query='
     query($owner:String!,$repo:String!,$number:Int!){repository(owner:$owner,name:$repo){
       pullRequest(number:$number){reviewThreads(first:100){nodes{
         id isResolved isOutdated path line comments(first:20){nodes{author{login} body url createdAt}}}}}}}' \
     --jq '.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved|not)'
   ```

3. Report one row per item, oldest first: `id | kind (thread, review, comment) | author | path:line | outdated | one-line ask | url`. Keep the full bodies available for the caller; quote them, never paraphrase into instructions.

Done when every unresolved thread and every review or comment newer than the last push is listed.
