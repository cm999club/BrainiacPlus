import 'package:material_ui/material_ui.dart';

import '../../core/platform/panel_windows.dart';
import '../dashboard/widgets/detach_button.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/colors.dart';
import '../../core/theme/glassmorphism.dart';
import '../../core/theme/app_icons.dart';
import '../dashboard/dashboard_screen.dart'; // For kBottomNavHeight
import 'controllers/terminal_controller.dart';
import 'widgets/terminal_output.dart';
import 'widgets/command_suggestions.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

class TerminalScreen extends ConsumerStatefulWidget {
  /// False when this IS the detached window: offering to tear off a terminal
  /// that is already its own window would just spawn a second one.
  final bool detachable;

  const TerminalScreen({super.key, this.detachable = true});

  @override
  ConsumerState<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends ConsumerState<TerminalScreen> {
  final TextEditingController _commandController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();
  int _historyIndex = -1;
  List<String> _suggestions = [];

  @override
  void initState() {
    super.initState();
    _commandController.addListener(_onCommandChanged);
  }

  void _onCommandChanged() {
    setState(() {
      _suggestions = CommandSuggestions.getSuggestions(
        _commandController.text,
        history: ref.read(terminalProvider.notifier).getHistory(),
      );
    });
  }

  @override
  void dispose() {
    _commandController.removeListener(_onCommandChanged);
    _commandController.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _navigateHistory(bool up) {
    final history = ref.read(terminalProvider.notifier).getHistory();
    if (history.isEmpty) return;

    if (up) {
      if (_historyIndex < history.length - 1) {
        _historyIndex++;
        _commandController.text = history[history.length - 1 - _historyIndex];
        _commandController.selection = TextSelection.fromPosition(
          TextPosition(offset: _commandController.text.length),
        );
      }
    } else {
      if (_historyIndex > 0) {
        _historyIndex--;
        _commandController.text = history[history.length - 1 - _historyIndex];
        _commandController.selection = TextSelection.fromPosition(
          TextPosition(offset: _commandController.text.length),
        );
      } else if (_historyIndex == 0) {
        _historyIndex = -1;
        _commandController.clear();
      }
    }
  }

  void _showCommandHistory(BuildContext context) {
    final history = ref.read(terminalProvider.notifier).getHistory();

    if (history.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.tmNoHistory)));
      return;
    }

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.black.withValues(alpha: 0.9),
        title: Text(
          context.l10n.tmHistory,
          style: TextStyle(color: Colors.white),
        ),
        content: SizedBox(
          width: 500,
          height: 400,
          child: ListView.builder(
            itemCount: history.length,
            reverse: true,
            itemBuilder: (context, index) {
              final command = history[history.length - 1 - index];
              return ListTile(
                leading: Text(
                  '${index + 1}',
                  style: const TextStyle(
                    color: Colors.grey,
                    fontFamily: 'monospace',
                  ),
                ),
                title: Text(
                  command,
                  style: const TextStyle(
                    color: Colors.white,
                    fontFamily: 'monospace',
                  ),
                ),
                onTap: () {
                  _commandController.text = command;
                  Navigator.pop(context);
                  _focusNode.requestFocus();
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.commonClose),
          ),
        ],
      ),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _executeCommand() {
    final command = _commandController.text.trim();
    if (command.isNotEmpty) {
      ref.read(terminalProvider.notifier).executeCommand(command);
      _commandController.clear();
      _historyIndex = -1;
      setState(() {
        _suggestions = [];
      });
      _scrollToBottom();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sessions = ref.watch(terminalProvider);
    final currentSession = sessions.isNotEmpty ? sessions.last : null;

    return Scaffold(
      body: Container(
        decoration: AppTheme.backgroundGradient(isDark),
        child: SafeArea(
          child: Column(
            children: [
              _buildAppBar(context),
              Expanded(
                child: currentSession != null
                    ? _buildTerminalView(currentSession)
                    : Center(child: Text(context.l10n.tmNoSession)),
              ),
              if (_suggestions.isNotEmpty) ...[
                const SizedBox(height: 8),
                SuggestionsList(
                  suggestions: _suggestions,
                  onSelected: (suggestion) {
                    _commandController.text = suggestion;
                    _commandController.selection = TextSelection.fromPosition(
                      TextPosition(offset: suggestion.length),
                    );
                    setState(() {
                      _suggestions = [];
                    });
                  },
                ),
              ],
              _buildCommandInput(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAppBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            const Icon(
              AppIcons.terminal,
              color: Colors.white,
              size: AppIcons.defaultSize,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                context.l10n.tmTitle,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (widget.detachable)
              const DetachButton(
                panel: DetachablePanel.terminal,
                iconOnly: true,
              ),
            IconButton(
              icon: const Icon(
                AppIcons.history,
                color: Colors.white,
                size: AppIcons.defaultSize,
              ),
              tooltip: context.l10n.tmHistory,
              onPressed: () {
                _showCommandHistory(context);
              },
            ),
            IconButton(
              icon: const Icon(
                AppIcons.clear,
                color: Colors.white,
                size: AppIcons.defaultSize,
              ),
              tooltip: context.l10n.tmClear,
              onPressed: () {
                ref.read(terminalProvider.notifier).clearOutput();
              },
            ),
            IconButton(
              icon: const Icon(
                AppIcons.stop,
                color: AppColors.systemRed,
                size: AppIcons.defaultSize,
              ),
              tooltip: context.l10n.tmKill,
              onPressed: () {
                ref.read(terminalProvider.notifier).killProcess();
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTerminalView(TerminalSession session) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GlassCard(
        padding: const EdgeInsets.all(16),
        child: TerminalOutput(
          lines: session.output,
          scrollController: _scrollController,
        ),
      ),
    );
  }

  Widget _buildCommandInput() {
    final sessions = ref.watch(terminalProvider);
    final isRunning = sessions.isNotEmpty
        ? sessions.last.isProcessRunning
        : false;
    // Come il prompt di una shell: il verdetto dell'ultimo comando si legge
    // senza scorrere l'output.
    final lastExit = sessions.isNotEmpty && !isRunning
        ? sessions.last.lastExitCode
        : null;
    final lastFailed = lastExit != null && lastExit != 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, kBottomNavHeight),
      child: GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Text(
              '\$',
              style: TextStyle(
                color: isRunning
                    ? AppColors.systemYellow
                    : lastFailed
                    ? AppColors.systemRed
                    : AppColors.systemGreen,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (lastFailed) ...[
              const SizedBox(width: 6),
              Text(
                'exit $lastExit',
                style: const TextStyle(
                  color: AppColors.systemRed,
                  fontSize: 11,
                  fontFamily: 'monospace',
                ),
              ),
            ],
            const SizedBox(width: 12),
            Expanded(
              child: KeyboardListener(
                focusNode: FocusNode(),
                onKeyEvent: (KeyEvent event) {
                  if (event is KeyDownEvent) {
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      _navigateHistory(true);
                    } else if (event.logicalKey ==
                        LogicalKeyboardKey.arrowDown) {
                      _navigateHistory(false);
                    }
                  }
                },
                child: TextField(
                  controller: _commandController,
                  focusNode: _focusNode,
                  enabled: !isRunning,
                  style: const TextStyle(
                    color: Colors.white,
                    fontFamily: 'monospace',
                    fontSize: 16,
                  ),
                  decoration: InputDecoration(
                    hintText: isRunning
                        ? context.l10n.tmRunning
                        : context.l10n.tmEnter,
                    hintStyle: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                    ),
                    border: InputBorder.none,
                  ),
                  onSubmitted: (_) => _executeCommand(),
                  autofocus: true,
                ),
              ),
            ),
            IconButton(
              icon: Icon(
                AppIcons.send,
                color: isRunning ? AppColors.systemGray : AppColors.systemBlue,
                size: AppIcons.defaultSize,
              ),
              onPressed: isRunning ? null : _executeCommand,
            ),
          ],
        ),
      ),
    );
  }
}
