import 'dart:async';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/platform/file_service.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

class FileManagerState {
  final String currentPath;
  final List<FileItem> files;
  final bool isLoading;
  final String? error;
  final bool showHidden;
  final List<String> navigationHistory;

  FileManagerState({
    required this.currentPath,
    required this.files,
    this.isLoading = false,
    this.error,
    this.showHidden = false,
    this.navigationHistory = const [],
  });

  FileManagerState copyWith({
    String? currentPath,
    List<FileItem>? files,
    bool? isLoading,
    String? error,
    bool? showHidden,
    List<String>? navigationHistory,
  }) {
    return FileManagerState(
      currentPath: currentPath ?? this.currentPath,
      files: files ?? this.files,
      isLoading: isLoading ?? this.isLoading,
      error: error,
      showHidden: showHidden ?? this.showHidden,
      navigationHistory: navigationHistory ?? this.navigationHistory,
    );
  }

  factory FileManagerState.initial({String? startPath}) {
    // The home directory must be resolved at RUNTIME: the previous
    // String.fromEnvironment('USER') was a compile-time lookup that always
    // fell back to the non-existent /home/user in normal builds.
    final home =
        startPath ??
        userHomeDir() ??
        '/home/${Platform.environment['USER'] ?? 'user'}';
    return FileManagerState(
      currentPath: home,
      files: [],
      navigationHistory: [home],
    );
  }
}

class FileManagerController extends StateNotifier<FileManagerState> {
  final FileService _fileService;

  FileManagerController({FileService? fileService, String? initialPath})
    : _fileService = fileService ?? FileService(),
      super(FileManagerState.initial(startPath: initialPath)) {
    loadFiles();
  }

  Future<void> loadFiles() async {
    state = state.copyWith(isLoading: true, error: null);

    try {
      final files = await _fileService.listFiles(
        state.currentPath,
        showHidden: state.showHidden,
      );

      state = state.copyWith(files: files, isLoading: false);
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  Future<void> navigateTo(String path) async {
    final newHistory = [...state.navigationHistory, path];
    state = state.copyWith(currentPath: path, navigationHistory: newHistory);
    await loadFiles();
  }

  Future<void> navigateBack() async {
    if (state.navigationHistory.length > 1) {
      final newHistory = state.navigationHistory.sublist(
        0,
        state.navigationHistory.length - 1,
      );
      state = state.copyWith(
        currentPath: newHistory.last,
        navigationHistory: newHistory,
      );
      await loadFiles();
    }
  }

  Future<void> navigateUp() async {
    final parts = state.currentPath.split('/')..removeLast();
    if (parts.isEmpty || parts.join('/').isEmpty) {
      await navigateTo('/');
    } else {
      await navigateTo(parts.join('/'));
    }
  }

  Future<void> toggleShowHidden() async {
    state = state.copyWith(showHidden: !state.showHidden);
    await loadFiles();
  }

  Future<void> deleteItem(String path) async {
    try {
      await _fileService.delete(path);
      await loadFiles();
    } catch (e) {
      state = state.copyWith(error: 'Failed to delete: $e');
    }
  }

  Future<void> renameItem(String path, String newName) async {
    try {
      await _fileService.rename(path, newName);
      await loadFiles();
    } catch (e) {
      state = state.copyWith(error: 'Failed to rename: $e');
    }
  }

  /// Creates the folder [name] in the current one. [name] is one entry
  /// name ([invalidEntryName]): before, `../x` or `a/b/c` created folders
  /// outside it, recursively.
  Future<void> createDirectory(String name) async {
    final invalid = invalidEntryName(name);
    if (invalid != null) {
      state = state.copyWith(error: 'Failed to create directory: $invalid');
      return;
    }
    try {
      final newPath = '${state.currentPath}/$name';
      await _fileService.createDirectory(newPath);
      await loadFiles();
    } catch (e) {
      state = state.copyWith(error: 'Failed to create directory: $e');
    }
  }
}

final fileManagerProvider =
    StateNotifierProvider<FileManagerController, FileManagerState>((ref) {
      return FileManagerController();
    });
