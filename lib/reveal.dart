/// 비어 있거나 잘못 입력된 칸으로 화면을 옮기고 커서를 두는 도우미.
library;

import 'package:flutter/material.dart';

/// [controller]를 쓰는 입력 칸을 찾는다. 목록 안에서 아직 그려지지 않았으면 null.
Element? _findField(BuildContext context, TextEditingController controller) {
  Element? found;
  void visit(Element element) {
    if (found != null) return;
    final widget = element.widget;
    if (widget is EditableText && widget.controller == controller) {
      found = element;
      return;
    }
    element.visitChildren(visit);
  }

  context.visitChildElements(visit);
  return found;
}

/// [controller]의 입력 칸이 보이도록 화면을 옮긴다. 긴 목록이라 아직 그려지지 않았으면
/// 화면을 한 쪽씩 내려 가며 찾는다. 찾으면 true.
Future<bool> revealField(
  BuildContext context,
  TextEditingController controller,
) async {
  var field = _findField(context, controller);
  if (field == null) {
    final position = _scrollPosition(context);
    if (position == null) return false;
    final start = position.pixels;
    final step = position.viewportDimension * 0.8;
    for (
      var offset = 0.0;
      offset <= position.maxScrollExtent + step;
      offset += step
    ) {
      position.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
      await WidgetsBinding.instance.endOfFrame;
      if (!context.mounted) return false;
      field = _findField(context, controller);
      if (field != null) break;
    }
    if (field == null) {
      position.jumpTo(start.clamp(0.0, position.maxScrollExtent));
      return false;
    }
  }
  await Scrollable.ensureVisible(
    field,
    alignment: 0.3,
    duration: const Duration(milliseconds: 300),
    curve: Curves.easeOut,
  );
  return true;
}

/// [controller]의 입력 칸에 커서를 둔다.
void focusField(BuildContext context, TextEditingController controller) {
  final field = _findField(context, controller);
  if (field == null) return;
  (field.widget as EditableText).focusNode.requestFocus();
}

/// 칸으로 화면을 옮기고, [explain]으로 무엇이 잘못됐는지 알린 뒤 그 칸에 커서를 둔다.
Future<void> revealAndExplain(
  BuildContext context,
  TextEditingController? controller,
  Future<void> Function() explain,
) async {
  if (controller != null) await revealField(context, controller);
  if (!context.mounted) return;
  await explain();
  if (controller != null && context.mounted) focusField(context, controller);
}

/// 화면에서 가장 큰(첫 번째로 찾은 세로) 스크롤 위치.
ScrollPosition? _scrollPosition(BuildContext context) {
  ScrollPosition? found;
  void visit(Element element) {
    if (found != null) return;
    if (element is StatefulElement && element.state is ScrollableState) {
      final state = element.state as ScrollableState;
      if (state.axisDirection == AxisDirection.down) {
        found = state.position;
        return;
      }
    }
    element.visitChildren(visit);
  }

  context.visitChildElements(visit);
  return found;
}

/// [context] 안의 첫 입력 칸에 커서를 둔다(폼 칸 하나의 context를 넘긴다).
void focusInside(BuildContext context) {
  EditableText? found;
  void visit(Element element) {
    if (found != null) return;
    if (element.widget case final EditableText field) {
      found = field;
      return;
    }
    element.visitChildren(visit);
  }

  context.visitChildElements(visit);
  found?.focusNode.requestFocus();
}
