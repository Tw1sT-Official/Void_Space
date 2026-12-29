import 'package:flutter/material.dart';

/// Adds a draggable scrollbar thumb to a long list or grid.
/// The thumb shows while scrolling, then fades; short lists get none.
class FastScroll extends StatefulWidget {
  const FastScroll({super.key, required this.color, required this.builder});

  final Color color;

  /// Must pass the controller to the scroll view it returns.
  final Widget Function(ScrollController controller) builder;

  @override
  State<FastScroll> createState() => _FastScrollState();
}

class _FastScrollState extends State<FastScroll> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawScrollbar(
      controller: _controller,
      interactive: true,
      thickness: 8,
      radius: const Radius.circular(8),
      minThumbLength: 56,
      thumbColor: widget.color.withOpacity(0.85),
      timeToFade: const Duration(milliseconds: 1500),
      child: widget.builder(_controller),
    );
  }
}
