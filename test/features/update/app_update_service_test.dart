import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cat_ball/features/update/application/app_update_service.dart';
import 'package:cat_ball/features/update/domain/app_update_info.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockUpdateHttpAdapter implements HttpClientAdapter {
  _MockUpdateHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);
}

void main() {
  group('AppUpdateService 平台资产匹配与 SHA-256 校验', () {
    const assets = [
      AppReleaseAsset(
        name: 'gomao-android-universal.apk',
        downloadUrl: 'https://example.com/universal.apk',
        sizeBytes: 30000000,
      ),
      AppReleaseAsset(
        name: 'gomao-android-arm64-v8a.apk',
        downloadUrl: 'https://example.com/arm64.apk',
        sizeBytes: 22000000,
      ),
      AppReleaseAsset(
        name: 'gomao-macos-universal.dmg',
        downloadUrl: 'https://example.com/macos.dmg',
        sizeBytes: 40000000,
      ),
      AppReleaseAsset(
        name: 'gomao-windows-x64.exe',
        downloadUrl: 'https://example.com/win.exe',
        sizeBytes: 35000000,
      ),
      AppReleaseAsset(
        name: 'gomao-linux-x64.AppImage',
        downloadUrl: 'https://example.com/linux.AppImage',
        sizeBytes: 38000000,
      ),
    ];

    test('按 Android / macOS / Windows / Linux 精准匹配对应安装包', () {
      expect(
        AppUpdateService.matchAssetForPlatform(assets, 'android')?.name,
        'gomao-android-arm64-v8a.apk',
      );
      expect(
        AppUpdateService.matchAssetForPlatform(assets, 'macos')?.name,
        'gomao-macos-universal.dmg',
      );
      expect(
        AppUpdateService.matchAssetForPlatform(assets, 'windows')?.name,
        'gomao-windows-x64.exe',
      );
      expect(
        AppUpdateService.matchAssetForPlatform(assets, 'linux')?.name,
        'gomao-linux-x64.AppImage',
      );
      expect(AppUpdateService.matchAssetForPlatform(assets, 'ios'), isNull);
    });

    test('解析 checksums.txt 并对下载文件执行 SHA-256 校验（篡改文件拒绝安装）', () async {
      final payloadBytes = Uint8List.fromList(utf8.encode('fake-apk-binary'));
      final validHash = sha256.convert(payloadBytes).toString();
      final checksumsText =
          '$validHash  gomao-android-arm64-v8a.apk\n'
          '${'0' * 64}  other.dmg\n';

      expect(
        AppUpdateService.parseSha256FromChecksums(
          checksumsText,
          'gomao-android-arm64-v8a.apk',
        ),
        validHash,
      );

      final dio = Dio();
      dio.httpClientAdapter = _MockUpdateHttpAdapter((options) async {
        if (options.path.contains('/releases/latest')) {
          return ResponseBody.fromString(
            jsonEncode({
              'tag_name': 'v2.2.0',
              'body': '## 新特性\n- 支持应用内更新',
              'html_url':
                  'https://github.com/imehc/cat_ball/releases/tag/v2.2.0',
              'assets': [
                {
                  'name': 'gomao-android-arm64-v8a.apk',
                  'browser_download_url':
                      'https://github.com/imehc/cat_ball/releases/download/v2.2.0/gomao-android-arm64-v8a.apk',
                  'size': payloadBytes.length,
                },
                {
                  'name': 'checksums.txt',
                  'browser_download_url':
                      'https://github.com/imehc/cat_ball/releases/download/v2.2.0/checksums.txt',
                  'size': checksumsText.length,
                },
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        if (options.path.endsWith('checksums.txt')) {
          return ResponseBody.fromString(checksumsText, 200);
        }
        return ResponseBody(Stream.value(payloadBytes), 200);
      });

      final service = AppUpdateService(
        dio: dio,
        currentVersionProvider: () async => '2.0.0',
      );

      final info = await service.checkForUpdate(
        targetPlatformOverride: 'android',
      );
      expect(info.hasUpdate, isTrue);
      expect(info.tagName, 'v2.2.0');
      expect(
        info.matchedAsset?.downloadUrl,
        startsWith('https://github.com/imehc/cat_ball/releases/download/'),
      );
      expect(info.expectedSha256, validHash);

      final tempDir = await Directory.systemTemp.createTemp('gomao_upd_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      // 校验通过
      final downloaded = await service.downloadAndVerify(
        asset: info.matchedAsset!,
        expectedSha256: validHash,
        downloadDirectory: tempDir,
      );
      expect(await downloaded.exists(), isTrue);

      // 已缓存且通过 SHA-256 校验的安装包应直接复用
      final reused = await service.downloadAndVerify(
        asset: info.matchedAsset!,
        expectedSha256: validHash,
        downloadDirectory: tempDir,
      );
      expect(reused.path, downloaded.path);

      // 校验失败应抛出 StateError
      await expectLater(
        service.downloadAndVerify(
          asset: info.matchedAsset!,
          expectedSha256: 'f' * 64,
          downloadDirectory: tempDir,
        ),
        throwsStateError,
      );

      // 404 / 403 / 超时错误转换为中文友好提示
      expect(
        AppUpdateService.formatUpdateError(
          DioException.badResponse(
            statusCode: 404,
            requestOptions: RequestOptions(path: '/releases/latest'),
            response: Response(
              statusCode: 404,
              requestOptions: RequestOptions(path: '/releases/latest'),
            ),
          ),
        ),
        contains('正式 Release'),
      );
      expect(
        AppUpdateService.formatUpdateError(
          DioException.connectionTimeout(
            timeout: const Duration(seconds: 20),
            requestOptions: RequestOptions(path: '/releases/latest'),
          ),
        ),
        contains('超时'),
      );
    });
  });
}
