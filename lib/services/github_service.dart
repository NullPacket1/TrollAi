import 'dart:convert';

import 'package:http/http.dart' as http;

/// Read-only access to one GitHub repository. The token only goes to GitHub.
class GitHubService {
  GitHubService(this.repo, this.token, {http.Client? client})
      : _client = client ?? http.Client();

  final String repo;
  final String token;
  final http.Client _client;

  Future<List<int>> _get(List<String> path, String accept, [Map<String, String>? query]) async {
    if (!RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(repo)) {
      throw const FormatException('Enter the repository as owner/name.');
    }
    final response = await _client.get(
      Uri(scheme: 'https', host: 'api.github.com', pathSegments: ['repos', ...repo.split('/'), ...path], queryParameters: query),
      headers: {
        'Accept': accept,
        'User-Agent': 'TroLAi',
        if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      },
    ).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw FormatException('GitHub returned ${response.statusCode}. Check the repository name, token access and rate limit.');
    }
    return response.bodyBytes;
  }

  Future<List<String>> listFiles() async {
    final data = jsonDecode(utf8.decode(await _get(['git', 'trees', 'HEAD'], 'application/vnd.github+json', {'recursive': '1'})));
    return [
      for (final item in data['tree'] as List)
        if (item['type'] == 'blob') item['path'] as String,
    ];
  }

  Future<String> readFile(String path) async {
    final bytes = await _get(['contents', ...path.split('/')], 'application/vnd.github.raw+json');
    if (bytes.length > 200 * 1024) throw const FormatException('File is larger than 200 KB.');
    if (bytes.contains(0)) throw const FormatException('That is not a text file.');
    return utf8.decode(bytes);
  }

  Future<Map<String, dynamic>> _call(String method, List<String> path, [Map<String, dynamic>? body, Map<String, String>? query]) async {
    if (token.isEmpty || !RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(repo)) {
      throw const FormatException('Connect a repository with a token first.');
    }
    final request = http.Request(method,
        Uri(scheme: 'https', host: 'api.github.com', pathSegments: ['repos', ...repo.split('/'), ...path], queryParameters: query));
    request.headers.addAll({'Accept': 'application/vnd.github+json', 'User-Agent': 'TroLAi', 'Authorization': 'Bearer $token'});
    if (body != null) request.body = jsonEncode(body);
    final response = await http.Response.fromStream(await _client.send(request).timeout(const Duration(seconds: 30)));
    if (response.statusCode == 404 && method == 'GET') return {};
    if (response.statusCode >= 300) {
      throw FormatException('GitHub returned ${response.statusCode}. The token needs Contents and Pull requests write access.');
    }
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  }

  /// Commits one file on a new branch and opens a pull request. Returns its URL.
  Future<String> proposeFile(String path, String content, String title) async {
    final base = (await _call('GET', []))['default_branch'] as String;
    final ref = await _call('GET', ['git', 'ref', 'heads', ...base.split('/')]);
    final branch = 'trolai-docs-${DateTime.now().millisecondsSinceEpoch}';
    await _call('POST', ['git', 'refs'], {'ref': 'refs/heads/$branch', 'sha': ref['object']['sha']});
    final old = await _call('GET', ['contents', ...path.split('/')], null, {'ref': branch});
    await _call('PUT', ['contents', ...path.split('/')], {
      'message': title,
      'content': base64Encode(utf8.encode(content)),
      'branch': branch,
      if (old['sha'] != null) 'sha': old['sha'],
    });
    final pull = await _call('POST', ['pulls'], {'title': title, 'head': branch, 'base': base});
    return pull['html_url'] as String;
  }
}
