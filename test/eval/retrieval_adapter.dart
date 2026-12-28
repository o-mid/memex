import 'dart:async';
import 'dart:io';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:memex/agent/built_in_tools/file_tools.dart';
import 'package:memex/agent/security/file_permission_manager.dart';
import 'package:memex/agent/super_agent/super_agent.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/data/services/search_service.dart';

class RankedHit {
  RankedHit({
    required this.rank,
    required this.path,
    required this.resolvedIds,
    required this.channel,
  });

  final int rank;
  final String path;
  final List<String> resolvedIds;
  final String channel;

  Map<String, dynamic> toJson() => {
        'rank': rank,
        'path': path,
        'resolved_ids': resolvedIds,
        'channel': channel,
      };
}

class RetrievalRun {
  RetrievalRun({
    required this.pathLabel,
    required this.mode,
    required this.queryUsed,
    required this.hits,
    required this.intermediatePaths,
    required this.elapsedMs,
    this.error,
  });

  final String pathLabel;
  final String mode;
  final String queryUsed;
  final List<RankedHit> hits;
  final List<String> intermediatePaths;
  final int elapsedMs;
  final String? error;

  Map<String, dynamic> toJson() => {
        'path_label': pathLabel,
        'mode': mode,
        'query_used': queryUsed,
        'hits': hits.map((hit) => hit.toJson()).toList(),
        'intermediate_paths': intermediatePaths,
        'elapsed_ms': elapsedMs,
        'error': error,
      };
}

/// Test-only adapter around production read paths.
class RetrievalAdapter {
  RetrievalAdapter({
    required this.userId,
    required this.aliasByFactId,
  });

  final String userId;
  final Map<String, String> aliasByFactId;

  Future<RetrievalRun> searchServiceRaw(String query, {int limit = 5}) {
    return _timed(
      pathLabel: 'search_service',
      mode: 'direct_raw_query',
      queryUsed: query,
      run: () async {
        final pkm = await SearchService.instance.searchPkmFiles(
          userId,
          query,
          limit: limit,
        );
        final cards = await SearchService.instance.searchCards(
          query,
          limit: limit,
        );
        return _mergeSearchHits(pkm, cards, limit);
      },
    );
  }

  Future<RetrievalRun> grepRaw(String query, {int limit = 5}) {
    return _grep(
      query: query,
      pattern: query,
      mode: 'direct_raw_query',
      limit: limit,
    );
  }

  Future<RetrievalRun> grepScripted(String query, {int limit = 5}) {
    return _grep(
      query: query,
      pattern: scriptedPattern(query),
      mode: 'scripted_tool_call',
      limit: limit,
    );
  }

  /// Keyword chosen from the question text only. Expected IDs stay out.
  static String scriptedPattern(String query) {
    final latin = RegExp(r'[A-Za-z][A-Za-z0-9_-]{2,}')
        .allMatches(query)
        .map((m) => m.group(0)!)
        .where((word) => !_stopWords.contains(word.toLowerCase()))
        .toList();
    if (latin.isNotEmpty) return latin.first;
    final persian = RegExp(r'[\u0600-\u06FF]{2,}').firstMatch(query);
    if (persian != null) return persian.group(0)!;
    return query.trim();
  }

  Future<RetrievalRun> _grep({
    required String query,
    required String pattern,
    required String mode,
    required int limit,
  }) {
    return _timed(
      pathLabel: 'quick_query_grep',
      mode: mode,
      queryUsed: pattern,
      run: () async {
        final fs = FileSystemService.instance;
        final workspace = fs.getWorkspacePath(userId);
        final factory = FileToolFactory(
          permissionManager: FilePermissionManager(
            userId,
            SuperAgent.buildPermissionRules(
              workspacePath: workspace,
              factsPath: fs.getFactsPath(userId),
              factsAssetsPath: fs.getAssetsPath(userId),
              quickQuery: true,
            ),
          ),
          workingDirectory: workspace,
        );
        final tool = factory.buildGrepTool();
        final raw = await _invokeGrep(tool, {
          'pattern': pattern,
          'path': '/',
          'output_mode': 'content',
          'i': true,
          'head_limit': limit,
          'n': true,
        });
        return _hitsFromGrep(raw.toString(), limit);
      },
    );
  }

  Future<RetrievalRun> _timed({
    required String pathLabel,
    required String mode,
    required String queryUsed,
    required Future<({List<RankedHit> hits, List<String> intermediate})>
        Function() run,
  }) async {
    final started = DateTime.now();
    try {
      final result = await run();
      return RetrievalRun(
        pathLabel: pathLabel,
        mode: mode,
        queryUsed: queryUsed,
        hits: result.hits,
        intermediatePaths: result.intermediate,
        elapsedMs: DateTime.now().difference(started).inMilliseconds,
      );
    } catch (error) {
      return RetrievalRun(
        pathLabel: pathLabel,
        mode: mode,
        queryUsed: queryUsed,
        hits: const [],
        intermediatePaths: const [],
        elapsedMs: DateTime.now().difference(started).inMilliseconds,
        error: error.toString(),
      );
    }
  }

  ({List<RankedHit> hits, List<String> intermediate}) _mergeSearchHits(
    List<Map<String, dynamic>> pkm,
    List<Map<String, dynamic>> cards,
    int limit,
  ) {
    final intermediate = <String>[
      ...pkm.map((row) => row['path']?.toString() ?? ''),
      ...cards.map((row) => 'card:${row['fact_id']}'),
    ];
    final hits = <RankedHit>[];
    final seen = <String>{};
    for (final row in pkm) {
      final path = row['path']?.toString() ?? '';
      if (path.isEmpty || !seen.add('pkm:$path')) continue;
      hits.add(
        RankedHit(
          rank: hits.length + 1,
          path: path,
          resolvedIds: _aliasesForText('${row['snippet'] ?? ''} $path'),
          channel: 'search_pkm',
        ),
      );
      if (hits.length >= limit) break;
    }
    if (hits.length < limit) {
      for (final row in cards) {
        final factId = row['fact_id']?.toString() ?? '';
        if (factId.isEmpty || !seen.add('card:$factId')) continue;
        hits.add(
          RankedHit(
            rank: hits.length + 1,
            path: 'Cards/$factId',
            resolvedIds: [
              if (aliasByFactId[factId] != null) aliasByFactId[factId]!,
            ],
            channel: 'search_cards',
          ),
        );
        if (hits.length >= limit) break;
      }
    }
    return (hits: hits, intermediate: intermediate);
  }

  ({List<RankedHit> hits, List<String> intermediate}) _hitsFromGrep(
    String raw,
    int limit,
  ) {
    if (raw.trim().isEmpty ||
        raw.contains('No matches found') ||
        raw.contains('No files found')) {
      return (hits: <RankedHit>[], intermediate: <String>[]);
    }
    final intermediate = <String>[];
    final hits = <RankedHit>[];
    final seen = <String>{};
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      intermediate.add(trimmed);
      final path = _pathFromGrepLine(trimmed);
      if (path == null || !seen.add(path)) continue;
      hits.add(
        RankedHit(
          rank: hits.length + 1,
          path: path,
          resolvedIds: _aliasesForPath(path, trimmed),
          channel: 'grep',
        ),
      );
      if (hits.length >= limit) break;
    }
    return (hits: hits, intermediate: intermediate);
  }

  List<String> _aliasesForText(String text) {
    final aliases = <String>[];
    for (final entry in aliasByFactId.entries) {
      if (text.contains(entry.key) || text.contains(entry.value)) {
        aliases.add(entry.value);
      }
    }
    return aliases;
  }

  List<String> _aliasesForPath(String path, String line) {
    final aliases = _aliasesForText('$line $path');
    if (aliases.isNotEmpty) return aliases;
    final fs = FileSystemService.instance;
    final workspace = fs.getWorkspacePath(userId);
    final candidates = <String>[
      path,
      if (!path.startsWith('/')) '$workspace/$path',
    ];
    for (final candidate in candidates) {
      final file = File(candidate);
      if (!file.existsSync()) continue;
      aliases.addAll(_aliasesForText(file.readAsStringSync()));
    }
    return aliases.toSet().toList();
  }

  String? _pathFromGrepLine(String line) {
    final match = RegExp(r'^([^:]+):').firstMatch(line);
    if (match != null) return match.group(1);
    if (line.startsWith('/') || line.contains('/')) return line;
    return null;
  }
}

Future<dynamic> _invokeGrep(Tool tool, Map<String, dynamic> args) async {
  final positionalArgs = <dynamic>[];
  final properties = tool.parameters['properties'] as Map;
  for (final entry in properties.entries) {
    final key = entry.key.toString();
    positionalArgs.add(args.containsKey(key) ? args[key] : null);
  }
  final result = Function.apply(tool.executable!, positionalArgs);
  if (result is Future) return await result;
  return result;
}

const _stopWords = {
  'the',
  'and',
  'for',
  'was',
  'did',
  'who',
  'what',
  'when',
  'which',
  'how',
  'why',
  'does',
  'has',
  'have',
  'are',
  'you',
  'our',
};
