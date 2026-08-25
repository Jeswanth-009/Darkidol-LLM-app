import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:highlight/languages/all.dart';

/// Markdown bubble widget for rendering assistant messages
class MarkdownBubble extends StatelessWidget {
  final String content;
  final bool isStreaming;

  const MarkdownBubble({
    super.key,
    required this.content,
    this.isStreaming = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MarkdownBody(
          data: content,
          selectable: true,
          styleSheet: MarkdownStyleSheet(
            p: const TextStyle(color: Colors.white, fontSize: 15, height: 1.5),
            h1: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold),
            h2: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
            h3: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
            h4: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
            h5: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
            h6: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
            code: TextStyle(
              color: Colors.pink[200],
              backgroundColor: const Color(0xFF1E1E2E),
              fontFamily: 'monospace',
              fontSize: 13,
            ),
            codeblockDecoration: BoxDecoration(
              color: const Color(0xFF1E1E2E),
              borderRadius: BorderRadius.circular(8),
            ),
            blockquote: TextStyle(
              color: Colors.grey[300],
              fontStyle: FontStyle.italic,
            ),
            blockquoteDecoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: Colors.grey[600]!, width: 4),
              ),
            ),
            listBullet: const TextStyle(color: Colors.white),
            tableHead: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            tableBody: const TextStyle(color: Colors.white),
            tableBorder: TableBorder.all(color: Colors.grey[600]!),
            horizontalRuleDecoration: BoxDecoration(
              border: Border(top: BorderSide(color: Colors.grey[600]!, width: 1)),
            ),
            a: TextStyle(color: Colors.blue[300], decoration: TextDecoration.underline),
            em: const TextStyle(color: Colors.white, fontStyle: FontStyle.italic),
            strong: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            del: TextStyle(color: Colors.grey[400], decoration: TextDecoration.lineThrough),
          ),
          builders: {
            'code': CodeBlockBuilder(),
          },
          onTapLink: (text, href, title) {
            // Handle link taps - could open URL or copy
            if (href != null) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Link: $href')),
              );
            }
          },
        ),
        // Streaming cursor
        if (isStreaming)
          Container(
            margin: const EdgeInsets.only(top: 4),
            child: const BlinkingCursor(),
          ),
      ],
    );
  }
}

/// Custom code block builder with syntax highlighting
class CodeBlockBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfter(element, preferredStyle) {
    String? language;
    String code = element.textContent;

    // Try to extract language from the element
    if (element.attributes.containsKey('class')) {
      final className = element.attributes['class']!;
      if (className.startsWith('language-')) {
        language = className.substring(9);
      }
    }

    // If it's inline code (no newlines), render simply
    if (!code.contains('\n')) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E2E),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          code,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 13,
            color: Colors.pink[200],
          ),
        ),
      );
    }

    // For code blocks, use syntax highlighting
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Language label
          if (language != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.grey[800],
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(8),
                  topRight: Radius.circular(8),
                ),
              ),
              child: Text(
                language,
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.grey[400],
                  fontFamily: 'monospace',
                ),
              ),
            ),
          // Code content
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: HighlightView(
              code.trim(),
              language: language ?? 'plaintext',
              theme: atomOneDarkTheme,
              textStyle: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Blinking cursor for streaming indication
class BlinkingCursor extends StatefulWidget {
  const BlinkingCursor({super.key});

  @override
  State<BlinkingCursor> createState() => _BlinkingCursorState();
}

class _BlinkingCursorState extends State<BlinkingCursor>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    )..repeat(reverse: true);
    _animation = Tween<double>(begin: 0, end: 1).animate(_controller);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return Opacity(
          opacity: _animation.value,
          child: child,
        );
      },
      child: Container(
        width: 8,
        height: 16,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}
