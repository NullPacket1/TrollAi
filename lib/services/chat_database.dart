import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import '../models/chat_message.dart';

class ChatDatabase {
  Database? _database;

  Future<Database> get database async {
    if (_database != null) return _database!;
    final root = Platform.isWindows || Platform.isLinux
        ? (await getApplicationSupportDirectory()).path
        : await getDatabasesPath();
    _database = await openDatabase(
      p.join(root, 'trolai_chats.db'),
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE threads (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            provider TEXT NOT NULL,
            model_id TEXT NOT NULL,
            connection_id TEXT,
            updated_at TEXT NOT NULL,
            payload TEXT NOT NULL
          )
        ''');
        await db.execute('CREATE INDEX idx_threads_updated_at ON threads(updated_at DESC)');
      },
    );
    return _database!;
  }

  Future<List<ChatThread>> loadThreads() async {
    final db = await database;
    final rows = await db.query('threads', orderBy: 'updated_at DESC');
    final threads = <ChatThread>[];
    for (final row in rows) {
      try {
        final value = jsonDecode(row['payload'] as String);
        if (value is Map) threads.add(ChatThread.fromJson(Map<String, dynamic>.from(value)));
      } on FormatException {
        // Skip a single malformed row instead of losing every saved conversation.
      } on TypeError {
        // Skip incompatible rows from an interrupted or old app version.
      }
    }
    return threads;
  }

  Future<void> saveThread(ChatThread thread) async {
    final db = await database;
    await db.insert(
      'threads',
      {
        'id': thread.id,
        'title': thread.title,
        'provider': thread.provider,
        'model_id': thread.modelId,
        'connection_id': thread.connectionId,
        'updated_at': thread.updatedAt.toIso8601String(),
        'payload': jsonEncode(thread.toJson()),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> saveThreads(List<ChatThread> threads) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('threads');
      final batch = txn.batch();
      for (final thread in threads) {
        batch.insert(
          'threads',
          {
            'id': thread.id,
            'title': thread.title,
            'provider': thread.provider,
            'model_id': thread.modelId,
            'connection_id': thread.connectionId,
            'updated_at': thread.updatedAt.toIso8601String(),
            'payload': jsonEncode(thread.toJson()),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> deleteThread(String id) async => (await database).delete('threads', where: 'id = ?', whereArgs: [id]);
  Future<void> clear() async => (await database).delete('threads');
  Future<void> close() async => _database?.close();
}
