import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

final _cmdMetacharacters = RegExp(r'[&|<>^%!"()\r\n]');

typedef SourceEditorProcessRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments, {
      required bool runInShell,
    });

/// Open the source in VS Code, returning whether a launch was accepted.
Future<bool> launchSourceEditor(
  String path, {
  required TargetPlatform platform,
  SourceEditorProcessRunner run = Process.run,
}) async {
  Future<bool> attempt(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
  }) async {
    try {
      final result = await run(executable, arguments, runInShell: runInShell);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  switch (platform) {
    case TargetPlatform.macOS:
      // Launch Services does not require the Terminal's PATH.
      if (await attempt('/usr/bin/open', [
        '-b',
        'com.microsoft.VSCode',
        path,
      ])) {
        return true;
      }
      return attempt('code', [path]);
    case TargetPlatform.windows:
      // The existing Windows installation uses a code.cmd launcher.
      // Batch files interpret shell metacharacters even without runInShell.
      if (!p.windows.isAbsolute(path) ||
          p.windows.isRootRelative(path) ||
          _cmdMetacharacters.hasMatch(path)) {
        return false;
      }
      return attempt('code', [path], runInShell: true);
    case TargetPlatform.linux:
      return attempt('code', [path]);
    default:
      return false;
  }
}
