import 'package:flutter_test/flutter_test.dart';
import 'package:fahmani/services/notification_router.dart';

void main() {
  group('روابط الاستفهام', () {
    test('https /requests/<id> يفتح شاشة الاستفهام', () {
      expect(NotificationRouter.routeForLink('https://www.fahemt.online/requests/req123'), '/requests/req123');
      expect(NotificationRouter.routeForLink('https://fahemt.online/requests/req123'), '/requests/req123');
    });

    test('https /meeting/<id> يفتح شاشة الاستفهام', () {
      expect(NotificationRouter.routeForLink('https://www.fahemt.online/meeting/req123'), '/requests/req123');
    });

    test('fahmny://meeting/<id> و fahmny://requests/<id>', () {
      expect(NotificationRouter.routeForLink('fahmny://meeting/req123'), '/requests/req123');
      expect(NotificationRouter.routeForLink('fahmny://requests/req123'), '/requests/req123');
    });

    test('روابط الكورسات والمجموعات زي ما هي', () {
      expect(NotificationRouter.routeForLink('https://www.fahemt.online/course/course-9'), '/course/course-9');
      expect(NotificationRouter.routeForLink('fahmny://course/course-9'), '/course/course-9');
      expect(NotificationRouter.routeForLink('fahmny://group/g1'), '/group/g1');
    });
  });

  group('بيانات الإشعار', () {
    test('joinPath له الأولوية على requestId', () {
      final route = NotificationRouter.routeFor({
        'joinPath': 'https://www.fahemt.online/requests/reqABC',
        'requestId': 'other',
        'type': 'istifham',
      });
      expect(route, '/requests/reqABC');
    });

    test('deeplink بحرف fahmny', () {
      expect(NotificationRouter.routeFor({'deeplink': 'fahmny://meeting/reqXYZ'}), '/requests/reqXYZ');
    });

    test('إشعار استفهام بـ requestId يفتح الشاشة مش الجلسة', () {
      expect(NotificationRouter.routeFor({'requestId': 'req1', 'type': 'istifham'}), '/requests/req1');
    });

    test('إشعار جلسة بـ requestId يفضل على /meeting', () {
      expect(NotificationRouter.routeFor({'requestId': 'req1', 'type': 'session'}), '/meeting/req1');
    });

    test('الإشعارات القديمة من غير رابط زي ما هي', () {
      expect(NotificationRouter.routeFor({'groupId': 'g1'}), '/group/g1');
      expect(NotificationRouter.routeFor({'courseId': 'c1', 'lessonId': 'l2'}), '/course/c1/lesson/l2');
    });
  });
}
