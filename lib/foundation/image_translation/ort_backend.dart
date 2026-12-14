/// Device-local ONNX execution preference. Auto is never passed to ORT.
enum TranslationBackend {
  auto,
  cpu,
  directML,
  cuda,
  coreML,
  xnnpack,
  nnapi;

  static List<TranslationBackend> candidates(String os) => switch (os) {
    'windows' => const [cuda, directML],
    'linux' => const [cuda],
    'ios' || 'macos' => const [coreML, xnnpack],
    'android' => const [xnnpack, nnapi],
    _ => const [],
  };
}
