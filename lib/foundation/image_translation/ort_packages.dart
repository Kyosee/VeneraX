import 'package:venera/foundation/image_translation/ort_backend.dart';

class OrtPackage {
  final String url;
  final int bytes;
  final String sha256;
  final Map<String, String> files;

  const OrtPackage({
    required this.url,
    required this.bytes,
    required this.sha256,
    required this.files,
  });
}

const _nuget = 'https://api.nuget.org/v3-flatcontainer';
const _ortNotices = {
  'LICENSE': 'onnxruntime-LICENSE.txt',
  'ThirdPartyNotices.txt': 'onnxruntime-ThirdPartyNotices.txt',
};

// These native binaries target x64 only. Never install them over the CPU runtime.
const ortPackages = <String, Map<TranslationBackend, List<OrtPackage>>>{
  'windows': {
    TranslationBackend.directML: [
      OrtPackage(
        url:
            '$_nuget/microsoft.ml.onnxruntime.directml/1.22.0/'
            'microsoft.ml.onnxruntime.directml.1.22.0.nupkg',
        bytes: 17898472,
        sha256:
            '29f9872d786236b79aa83f94482f3a17c14297e4833768d6d0ed4883ee732e60',
        files: {
          'runtimes/win-x64/native/onnxruntime.dll': 'onnxruntime.dll',
          'runtimes/win-x64/native/onnxruntime_providers_shared.dll':
              'onnxruntime_providers_shared.dll',
          ..._ortNotices,
        },
      ),
      OrtPackage(
        url:
            '$_nuget/microsoft.ai.directml/1.15.4/'
            'microsoft.ai.directml.1.15.4.nupkg',
        bytes: 202292617,
        sha256:
            '4e7cb7ddce8cf837a7a75dc029209b520ca0101470fcdf275c1f49736a3615b9',
        files: {
          'bin/x64-win/DirectML.dll': 'DirectML.dll',
          'LICENSE.txt': 'DirectML-LICENSE.txt',
          'ThirdPartyNotices.txt': 'DirectML-ThirdPartyNotices.txt',
        },
      ),
    ],
    TranslationBackend.cuda: [
      OrtPackage(
        url:
            '$_nuget/microsoft.ml.onnxruntime.gpu.windows/1.22.0/'
            'microsoft.ml.onnxruntime.gpu.windows.1.22.0.nupkg',
        bytes: 207686427,
        sha256:
            '5496c77ed4ea1835caf27fe2f1cc3e52f68fc4a29c3dd84125b8e15c0e444daa',
        files: {
          'runtimes/win-x64/native/onnxruntime.dll': 'onnxruntime.dll',
          'runtimes/win-x64/native/onnxruntime_providers_cuda.dll':
              'onnxruntime_providers_cuda.dll',
          'runtimes/win-x64/native/onnxruntime_providers_shared.dll':
              'onnxruntime_providers_shared.dll',
          ..._ortNotices,
        },
      ),
    ],
  },
  'linux': {
    TranslationBackend.cuda: [
      OrtPackage(
        url:
            '$_nuget/microsoft.ml.onnxruntime.gpu.linux/1.22.0/'
            'microsoft.ml.onnxruntime.gpu.linux.1.22.0.nupkg',
        bytes: 227384342,
        sha256:
            'd3dabd8235b7a04a67838a3b93437420f1a709528a8d8611e08bedbb08206d1d',
        files: {
          'runtimes/linux-x64/native/libonnxruntime.so': 'libonnxruntime.so.1',
          'runtimes/linux-x64/native/libonnxruntime_providers_cuda.so':
              'libonnxruntime_providers_cuda.so',
          'runtimes/linux-x64/native/libonnxruntime_providers_shared.so':
              'libonnxruntime_providers_shared.so',
          ..._ortNotices,
        },
      ),
    ],
  },
};
