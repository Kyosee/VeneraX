import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/context.dart';
import 'package:venera/foundation/image_translation/translation_acceleration.dart';
import 'package:venera/utils/translations.dart';

class TranslationAccelerationSetting extends StatelessWidget {
  const TranslationAccelerationSetting({
    super.key,
    required this.selected,
    required this.onChanged,
    this.available = TranslationAcceleration.available,
    this.downloads,
    this.installed = TranslationAcceleration.installed,
    this.downloadBytes = TranslationAcceleration.downloadBytes,
    this.download = TranslationAcceleration.download,
  });

  final TranslationBackend selected;
  final Future<void> Function(TranslationBackend) onChanged;
  final Future<List<TranslationBackend>> Function() available;
  final List<TranslationBackend>? downloads;
  final bool Function(TranslationBackend) installed;
  final int Function(TranslationBackend) downloadBytes;
  final Future<void> Function(
    TranslationBackend, {
    required void Function(double) onProgress,
    required CancelToken cancelToken,
  })
  download;

  static String _name(TranslationBackend backend) => switch (backend) {
    TranslationBackend.auto => 'Automatic'.tl,
    TranslationBackend.cpu => 'CPU only'.tl,
    TranslationBackend.directML => 'DirectML',
    TranslationBackend.cuda => 'CUDA',
    TranslationBackend.coreML => 'Core ML',
    TranslationBackend.xnnpack => 'XNNPACK (CPU)',
    TranslationBackend.nnapi => 'NNAPI',
  };

  static String _status(TranslationAccelerationReport? report) {
    if (report == null || report.used.isEmpty) return 'No recent OCR run'.tl;
    final modes = report.used.map(
      (backend) => backend == TranslationBackend.cpu ? 'CPU' : _name(backend),
    );
    final last = 'Last OCR run used @modes'.tlParams({
      'modes': modes.join(' + '),
    });
    return report.fellBack ? '$last · ${'CPU fallback used'.tl}' : last;
  }

  Future<void> _choose(BuildContext context) async {
    final choice = await showDialog<TranslationBackend>(
      context: context,
      builder: (_) => _AccelerationDialog(this),
    );
    if (choice == null || choice == selected || !context.mounted) return;
    try {
      await onChanged(choice);
    } catch (_) {
      if (context.mounted) {
        context.showMessage(message: 'Could not save the OCR preference.'.tl);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text('Local OCR acceleration'.tl),
      subtitle: ValueListenableBuilder(
        valueListenable: TranslationAcceleration.lastRun,
        builder: (context, report, _) => Text(
          '${'This device'.tl} · ${_name(selected)}\n${_status(report)}',
        ),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _choose(context),
    );
  }
}

class _AccelerationDialog extends StatefulWidget {
  const _AccelerationDialog(this.setting);

  final TranslationAccelerationSetting setting;

  @override
  State<_AccelerationDialog> createState() => _AccelerationDialogState();
}

class _AccelerationDialogState extends State<_AccelerationDialog> {
  late Future<List<TranslationBackend>> _options = Future.sync(
    widget.setting.available,
  );
  TranslationBackend? _downloading;
  TranslationBackend? _failed;
  CancelToken? _cancel;
  double _progress = 0;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _download(TranslationBackend mode) async {
    if (_downloading != null) return;
    final token = CancelToken();
    setState(() {
      _cancel = token;
      _downloading = mode;
      _failed = null;
      _progress = 0;
    });
    try {
      await widget.setting.download(
        mode,
        cancelToken: token,
        onProgress: (value) {
          if (mounted && _cancel == token && !token.isCancelled) {
            setState(() => _progress = value);
          }
        },
      );
      if (mounted) _options = Future.sync(widget.setting.available);
    } catch (_) {
      if (!token.isCancelled) _failed = mode;
    } finally {
      if (mounted) {
        setState(() {
          _cancel = null;
          _downloading = null;
        });
      }
    }
  }

  Widget? _requirements(TranslationBackend mode) => switch (mode) {
    TranslationBackend.directML => Text(
      'Microsoft GPU acceleration for Windows. Works with DirectX 12 graphics from NVIDIA, AMD or Intel. No CUDA required.'
          .tl,
    ),
    TranslationBackend.cuda => Text(
      'Requires an NVIDIA GPU, CUDA 12 and cuDNN 9.'.tl,
    ),
    _ => null,
  };

  Widget _package(TranslationBackend mode) {
    final current = mode == _downloading;
    final installed = !current && widget.setting.installed(mode);
    final failed = mode == _failed;
    final size = widget.setting.downloadBytes(mode) / 1000000;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(TranslationAccelerationSetting._name(mode)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (installed)
            Text(
              'Installed but unavailable. Check your hardware and drivers.'.tl,
            )
          else
            Text('${size.toStringAsFixed(1)} MB'),
          if (_requirements(mode) case final requirements?) requirements,
          if (current) ...[
            LinearProgressIndicator(value: _progress),
            Text('${(_progress * 100).round()}%'),
          ],
          if (failed) Text('Download failed'.tl),
        ],
      ),
      trailing: installed
          ? null
          : IconButton(
              tooltip: current
                  ? 'Cancel download'.tl
                  : failed
                  ? 'Retry'.tl
                  : 'Download'.tl,
              icon: Icon(
                current
                    ? Icons.close
                    : failed
                    ? Icons.refresh
                    : Icons.download,
              ),
              onPressed: current
                  ? () => _cancel?.cancel()
                  : _downloading == null
                  ? () => _download(mode)
                  : null,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.setting.selected;
    return ContentDialog(
      title: 'Local OCR acceleration'.tl,
      icon: Icons.speed,
      content: FutureBuilder<List<TranslationBackend>>(
        future: _options,
        builder: (context, snapshot) {
          final modes = [
            TranslationBackend.auto,
            TranslationBackend.cpu,
            ...?snapshot.data,
          ];
          final ready = snapshot.connectionState == ConnectionState.done;
          final packages =
              widget.setting.downloads ?? TranslationAcceleration.downloads;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final mode in modes)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(TranslationAccelerationSetting._name(mode)),
                  subtitle: mode == TranslationBackend.auto
                      ? Text(
                          'Tests text detection on this device and keeps a faster option if results match. The first run may take longer.'
                              .tl,
                        )
                      : _requirements(mode),
                  selected: selected == mode,
                  trailing: selected == mode ? const Icon(Icons.check) : null,
                  onTap: _downloading == null
                      ? () => Navigator.pop(context, mode)
                      : null,
                ),
              if (!ready)
                Text('Checking'.tl)
              else if (snapshot.hasError)
                Text('Could not check acceleration options.'.tl)
              else if (!modes.contains(selected))
                Text(
                  '@mode is unavailable. OCR will use the CPU.'.tlParams({
                    'mode': TranslationAccelerationSetting._name(selected),
                  }),
                ),
              if (ready && !snapshot.hasError)
                for (final mode in packages)
                  if (!modes.contains(mode)) _package(mode),
              const SizedBox(height: 8),
              Text(
                'Available modes vary by device and model. Some steps may still use the CPU. Online translation and text removal are unchanged.'
                    .tl,
              ),
            ],
          );
        },
      ),
    );
  }
}
