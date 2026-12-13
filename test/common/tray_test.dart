import 'package:fl_clash/common/tray.dart';
import 'package:test/test.dart';

void main() {
  group('AppTray.getTrayIcon', () {
    final windows = AppTray.forPlatform(isMacOS: false, isWindows: true);
    final macOS = AppTray.forPlatform(isMacOS: true, isWindows: false);
    final linux = AppTray.forPlatform(isMacOS: false, isWindows: false);

    test('windows loads ico files from the windows directory', () {
      expect(
        windows.getTrayIcon(isStart: false, tunEnable: false, safeMode: false),
        'assets/images/tray/windows/status_1.ico',
      );
      expect(
        windows.getTrayIcon(isStart: true, tunEnable: false, safeMode: false),
        'assets/images/tray/windows/status_2.ico',
      );
      expect(
        windows.getTrayIcon(isStart: true, tunEnable: true, safeMode: false),
        'assets/images/tray/windows/status_3.ico',
      );
    });

    test('linux loads png files from the unix directory', () {
      expect(
        linux.getTrayIcon(isStart: false, tunEnable: false, safeMode: false),
        'assets/images/tray/unix/status_1.png',
      );
      expect(
        linux.getTrayIcon(isStart: true, tunEnable: false, safeMode: false),
        'assets/images/tray/unix/status_2.png',
      );
      expect(
        linux.getTrayIcon(isStart: true, tunEnable: true, safeMode: false),
        'assets/images/tray/unix/status_3.png',
      );
    });

    for (final monochrome in [true, false]) {
      test('macOS has five distinct modes with monochrome=$monochrome', () {
        final seen = <String>{};
        for (final (started, proxy, tun, status) in [
          (false, true, true, MacTrayStatus.stopped),
          (true, false, false, MacTrayStatus.running),
          (true, true, false, MacTrayStatus.systemProxy),
          (true, false, true, MacTrayStatus.tun),
          (true, true, true, MacTrayStatus.both),
        ]) {
          final path = macOS.getTrayIcon(
            isStart: started,
            systemProxy: proxy,
            tunEnable: tun,
            safeMode: false,
            monochrome: monochrome,
          );
          expect(path, status.asset(monochrome));
          expect(seen.add(path), isTrue);
        }
      });
    }

    test('safe mode shows its own icon whatever the core is doing', () {
      for (final (isStart, tunEnable) in [
        (false, false),
        (true, false),
        (true, true),
      ]) {
        expect(
          windows.getTrayIcon(
            isStart: isStart,
            tunEnable: tunEnable,
            safeMode: true,
          ),
          'assets/images/tray/windows/status_4.ico',
        );
        expect(
          linux.getTrayIcon(
            isStart: isStart,
            tunEnable: tunEnable,
            safeMode: true,
          ),
          'assets/images/tray/unix/status_4.png',
        );
        expect(
          macOS.getTrayIcon(
            isStart: isStart,
            tunEnable: tunEnable,
            safeMode: true,
          ),
          'assets/images/tray/macos/status_4.png',
        );
      }
    });
  });
}
