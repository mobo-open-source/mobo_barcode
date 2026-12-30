import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/shared/helper/serial_queue.dart';

void main() {
  group('SerialQueue', () {
    test('runs tasks strictly one at a time, in submission order', () async {
      final queue = SerialQueue();
      final active = <int>[];
      final maxConcurrent = <int>[0];
      final order = <int>[];

      Future<int> task(int id, Duration delay) async {
        active.add(id);
        maxConcurrent[0] =
            active.length > maxConcurrent[0] ? active.length : maxConcurrent[0];
        await Future.delayed(delay);
        active.remove(id);
        order.add(id);
        return id;
      }

      // Task 1 is the slowest; if the queue let 2 and 3 run concurrently with
      // it, they would finish (and appear in `order`) before task 1 does.
      final futures = [
        queue.run(() => task(1, const Duration(milliseconds: 30))),
        queue.run(() => task(2, const Duration(milliseconds: 5))),
        queue.run(() => task(3, const Duration(milliseconds: 5))),
      ];

      final results = await Future.wait(futures);

      expect(maxConcurrent[0], 1, reason: 'no two tasks ran at the same time');
      expect(order, [1, 2, 3]);
      // Each caller still gets back its own task's own result.
      expect(results, [1, 2, 3]);
    });

    test('a failing task does not block the ones queued after it', () async {
      final queue = SerialQueue();

      final failing = queue.run<int>(() => Future.error(Exception('boom')));
      final following = queue.run(() async => 42);

      await expectLater(failing, throwsA(isA<Exception>()));
      expect(await following, 42);
    });

    test('pendingCount tracks the backlog and drains to zero', () async {
      final queue = SerialQueue();
      expect(queue.isBusy, isFalse);

      final first = queue.run(() => Future.delayed(
            const Duration(milliseconds: 20),
            () => 1,
          ));
      final second = queue.run(() => Future.value(2));

      expect(queue.pendingCount, 2);
      expect(queue.isBusy, isTrue);

      await Future.wait([first, second]);

      expect(queue.pendingCount, 0);
      expect(queue.isBusy, isFalse);
    });

    test('a caller only waits for its own task, not later ones', () async {
      final queue = SerialQueue();
      final first = queue.run(() => Future.value('first'));
      // The second task is queued after, but the first caller's await must
      // not be made to wait for it too.
      queue.run(
        () => Future.delayed(const Duration(milliseconds: 50), () => 'second'),
      );

      expect(await first, 'first');
    });
  });
}
