/// The collapsible "Technical details" panel for the generation screen.
///
/// Applix used to print every generation event - planner output, provider
/// round-trips, continuation notes, audit results, the whole generated document
/// - straight into the form. On a phone that filled the screen with a developer
/// console and pushed the part the user cares about (name, status, progress,
/// Cancel) out of view.
///
/// The information is still there and still useful for debugging; it now lives
/// behind one collapsed row. Behaviour that matters:
///
///   * **Collapsed by default.** The user sees a clean builder.
///   * **New events never expand it.** Expansion is owned by the caller (or by
///     this widget's own state when uncontrolled) and is never derived from
///     `entries.length`, so appending a line cannot open the panel.
///   * **Collapsible again at any time**, and it does not push the main UI down:
///     the body is height-capped and scrolls internally.
///   * **No aggressive auto-scroll**: the body has its own scroll controller and
///     nothing calls `animateTo`.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Severity of one technical event, used only for colour.
enum GenerationLogLevel { info, success, warning, error }

/// One technical event.
class GenerationLogEntry {
  final String text;
  final GenerationLogLevel level;
  final DateTime at;

  GenerationLogEntry(this.text,
      {this.level = GenerationLogLevel.info, DateTime? at})
      : at = at ?? DateTime.now();

  String get clock {
    String two(int n) => n < 10 ? '0$n' : '$n';
    return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  }

  Color get color {
    switch (level) {
      case GenerationLogLevel.info:
        return const Color(0xFF9AA4BF);
      case GenerationLogLevel.success:
        return const Color(0xFF69F0AE);
      case GenerationLogLevel.warning:
        return const Color(0xFFFFC46B);
      case GenerationLogLevel.error:
        return const Color(0xFFFF8A8A);
    }
  }
}

class GenerationLogPanel extends StatefulWidget {
  static const panelKey = Key('generation-log-panel');
  static const toggleKey = Key('generation-log-toggle');
  static const bodyKey = Key('generation-log-body');
  static const codeToggleKey = Key('generation-log-code-toggle');
  static const codeKey = Key('generation-log-code');
  static const copyKey = Key('generation-log-copy');

  final List<GenerationLogEntry> entries;

  /// The raw generated document, shown in its own nested collapsible section.
  final String? code;

  /// True while generation is running (drives the header spinner only).
  final bool busy;

  final String title;

  /// When non-null the panel is controlled: the parent owns the expansion state.
  /// When null the panel keeps its own state, collapsed by default.
  final bool? expanded;
  final ValueChanged<bool>? onExpansionChanged;

  const GenerationLogPanel({
    super.key,
    required this.entries,
    this.code,
    this.busy = false,
    this.title = 'Technical details',
    this.expanded,
    this.onExpansionChanged,
  });

  @override
  State<GenerationLogPanel> createState() => _GenerationLogPanelState();
}

class _GenerationLogPanelState extends State<GenerationLogPanel> {
  bool _internalExpanded = false;
  final ScrollController _controller = ScrollController();

  bool get _isExpanded => widget.expanded ?? _internalExpanded;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    final next = !_isExpanded;
    if (widget.expanded == null) {
      setState(() => _internalExpanded = next);
    }
    widget.onExpansionChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.entries.length;
    final codeSize = widget.code?.length ?? 0;
    final media = MediaQuery.maybeOf(context);
    // Cap the body so the panel can never take more than roughly a third of a
    // small phone screen, and always less than half. It scrolls internally.
    final maxBody = media == null
        ? 240.0
        : (media.size.height * 0.34).clamp(140.0, 280.0).toDouble();
    final subtitle = count == 1 ? '1 event' : '$count events';
    final expanded = _isExpanded;

    return Container(
      key: GenerationLogPanel.panelKey,
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF10101A),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF23233A)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Semantics(
          button: true,
          expanded: expanded,
          label: widget.title,
          child: InkWell(
            key: GenerationLogPanel.toggleKey,
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(children: [
                const Icon(Icons.terminal, size: 15, color: Colors.white38),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.white70,
                    ),
                  ),
                ),
                if (widget.busy)
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(
                          strokeWidth: 1.8, color: Color(0xFF6C8CFF)),
                    ),
                  ),
                Flexible(
                  child: Text(
                    codeSize > 0
                        ? '$subtitle \u00B7 '
                            '${(codeSize / 1024).toStringAsFixed(1)} KB'
                        : subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 10, color: Colors.white30),
                  ),
                ),
                Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: Colors.white38,
                ),
              ]),
            ),
          ),
        ),
        // Built only when expanded: an offstage ListView would still be laid out
        // and would keep a scroll position nobody can see.
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              // A fixed-height scroll area, not an unbounded column: a long log
              // must never push the generation UI off screen.
              Container(
                key: GenerationLogPanel.bodyKey,
                constraints: BoxConstraints(maxHeight: maxBody),
                width: double.infinity,
                decoration: BoxDecoration(
                  color: const Color(0xFF08080F),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF1E1E30)),
                ),
                child: widget.entries.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(10),
                        child: Text('Nothing logged yet.',
                            style:
                                TextStyle(fontSize: 11, color: Colors.white24)),
                      )
                    : Scrollbar(
                        controller: _controller,
                        child: ListView.builder(
                          controller: _controller,
                          padding: const EdgeInsets.all(10),
                          shrinkWrap: true,
                          itemCount: widget.entries.length,
                          itemBuilder: (context, index) {
                            final entry = widget.entries[index];
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: SelectableText(
                                '${entry.clock}  ${entry.text}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  height: 1.35,
                                  fontFamily: 'monospace',
                                  color: entry.color,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
              ),
              if (codeSize > 0) ...[
                const SizedBox(height: 8),
                _CodeSection(code: widget.code!, size: codeSize),
              ],
            ]),
          ),
      ]),
    );
  }
}

/// The generated source, in its own nested collapsible section.
class _CodeSection extends StatefulWidget {
  final String code;
  final int size;

  const _CodeSection({required this.code, required this.size});

  @override
  State<_CodeSection> createState() => _CodeSectionState();
}

class _CodeSectionState extends State<_CodeSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0C0C14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF1E1E30)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Expanded(
            child: InkWell(
              key: GenerationLogPanel.codeToggleKey,
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                child: Row(children: [
                  const Icon(Icons.code, size: 14, color: Colors.white38),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Generated code \u00B7 '
                      '${(widget.size / 1024).toStringAsFixed(1)} KB',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(fontSize: 11, color: Colors.white54),
                    ),
                  ),
                  Icon(_expanded ? Icons.expand_less : Icons.expand_more,
                      size: 16, color: Colors.white24),
                ]),
              ),
            ),
          ),
          IconButton(
            key: GenerationLogPanel.copyKey,
            tooltip: 'Copy code',
            iconSize: 15,
            visualDensity: VisualDensity.compact,
            color: Colors.white38,
            icon: const Icon(Icons.copy),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: widget.code));
              final messenger = ScaffoldMessenger.maybeOf(context);
              messenger?.showSnackBar(const SnackBar(
                content:
                    Text('Code copied', style: TextStyle(color: Colors.white)),
                backgroundColor: Color(0xFF1A1A2E),
                duration: Duration(seconds: 2),
              ));
            },
          ),
        ]),
        if (_expanded)
          Container(
            key: GenerationLogPanel.codeKey,
            constraints: const BoxConstraints(maxHeight: 200),
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF05050A),
              borderRadius: BorderRadius.circular(6),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                widget.code,
                style: const TextStyle(
                  fontSize: 9.5,
                  height: 1.3,
                  fontFamily: 'monospace',
                  color: Colors.white38,
                ),
              ),
            ),
          ),
      ]),
    );
  }
}
