import 'package:web/web.dart' as web;

void openGithubIssue(Uri uri) {
  web.window.open(uri.toString(), '_blank');
}
