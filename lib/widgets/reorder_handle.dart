import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Drag handle of a row in a [ReorderableListView] with
/// `buildDefaultDragHandles: false`.
///
/// The row lifts as soon as the handle is touched. A
/// [ReorderableDragStartListener] waits for movement instead, so a finger that
/// rests on the handle first loses the drag to any long press around it: the
/// row's own menu, or a [Tooltip].
///
/// Fills the space it is given, so the parent decides how large the touch
/// target is.
class ReorderHandle extends StatelessWidget {
  const ReorderHandle({super.key, required this.index, required this.tooltip});

  final int index;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return _GrabListener(
      index: index,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Tooltip(
          message: tooltip,
          // Only on mouse hover; a touch belongs to the drag.
          triggerMode: TooltipTriggerMode.manual,
          child: SizedBox.expand(
            child: Icon(
              Icons.drag_indicator,
              size: 28,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

class _GrabListener extends ReorderableDragStartListener {
  const _GrabListener({required super.index, required super.child});

  @override
  MultiDragGestureRecognizer createRecognizer() =>
      _GrabGestureRecognizer(debugOwner: this);
}

/// Wins the gesture on pointer down.
class _GrabGestureRecognizer extends MultiDragGestureRecognizer {
  _GrabGestureRecognizer({required super.debugOwner});

  _GrabPointerState? _newest;

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _newest = _GrabPointerState(event.position, event.kind, gestureSettings);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _newest?.grab();
    _newest = null;
  }

  @override
  String get debugDescription => 'grab';
}

class _GrabPointerState extends MultiDragPointerState {
  _GrabPointerState(super.initialPosition, super.kind, super.gestureSettings);

  void grab() => resolve(GestureDisposition.accepted);

  @override
  void accepted(GestureMultiDragStartCallback starter) =>
      starter(initialPosition);
}
