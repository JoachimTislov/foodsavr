/// VM and widget-test stand-in: records the last URL instead of opening a browser.
Uri? lastOpenedGithubIssueUri;

void openGithubIssue(Uri uri) {
  lastOpenedGithubIssueUri = uri;
}
