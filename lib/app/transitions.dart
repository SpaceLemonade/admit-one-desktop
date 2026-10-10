import 'dart:async';

import 'package:flutter/widgets.dart';

import 'disk_cache.dart';

/// Completes once the page that [context] belongs to has finished sliding in (at once if it is not
/// moving). Rows and grids wait for this before putting their artwork on screen: adding a dozen
/// pictures while the page is still moving makes the slide stutter, while adding them a moment
/// after it has stopped is invisible.
Future<void> afterPageTransition(BuildContext context) {
  final animation = ModalRoute.of(context)?.animation;
  if (animation == null || animation.status != AnimationStatus.forward) return Future.value();
  final done = Completer<void>();
  void listener(AnimationStatus status) {
    if (status != AnimationStatus.forward && !done.isCompleted) {
      animation.removeStatusListener(listener);
      perfMark('page slide finished');
      done.complete();
    }
  }

  animation.addStatusListener(listener);
  return done.future;
}
