// SPDX-License-Identifier: AGPL-3.0-or-later

/// Compiles native/ with Cargo. Cargo.lock names every crate with its checksum.
library;

import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

const _name = 'app_mail_native';

void main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final code = input.config.code;
  final target = _target(code);
  final sources = input.packageRoot.resolve('native/');
  final work = input.outputDirectoryShared.resolve('cargo/');
  final environment = Platform.environment;
  final home = environment['HOME'] ?? environment['USERPROFILE'] ?? '';
  final cargoHome = environment['CARGO_HOME'] ?? '$home/.cargo';

  final flags = [
    // No path of the computer that built it gets into the library.
    '--remap-path-prefix=$cargoHome=cargo',
    '--remap-path-prefix=${sources.toFilePath()}=native/',
    for (final argument in _linkerArguments(code)) '-Clink-arg=$argument',
  ];
  final compiler = switch (code.targetOS) {
    OS.android || OS.linux => code.cCompiler?.compiler.toFilePath(),
    _ => null,
  };
  final targetName = target.toUpperCase().replaceAll('-', '_');
  final (program, arguments) = await _cargo(target, cargoHome);
  final result = await Process.run(
    program,
    [
      ...arguments,
      'build',
      '--release',
      '--locked',
      '--lib',
      '--manifest-path=${sources.resolve('Cargo.toml').toFilePath()}',
      '--target=$target',
      '--target-dir=${work.toFilePath()}',
    ],
    environment: {
      'CARGO_ENCODED_RUSTFLAGS': flags.join('\x1f'),
      if (compiler != null) 'CARGO_TARGET_${targetName}_LINKER': compiler,
      if (code.targetOS == OS.macOS)
        'MACOSX_DEPLOYMENT_TARGET': _version(code.macOS.deploymentVersion),
      if (code.targetOS == OS.iOS)
        'IPHONEOS_DEPLOYMENT_TARGET': _version(code.iOS.deploymentVersion),
    },
  );
  if (result.exitCode != 0) {
    throw BuildError(message: 'cargo failed:\n${result.stderr}');
  }

  final file = code.targetOS.dylibFileName(_name);
  // Its own folder: Cargo writes over the one in the shared folder.
  final library = input.outputDirectory.resolve(file);
  File.fromUri(work.resolve('$target/release/$file'))
      .copySync(library.toFilePath());
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'src/library.dart',
      linkMode: DynamicLoadingBundled(),
      file: library,
    ),
  );
  output.dependencies.addAll([
    sources.resolve('Cargo.toml'),
    sources.resolve('Cargo.lock'),
    for (final file in Directory.fromUri(sources.resolve('src/')).listSync())
      file.uri,
  ]);
});

String _version(AppleVersion version) => '${version.major}.${version.minor}';

String _target(CodeConfig code) =>
    switch ((code.targetOS, code.targetArchitecture)) {
      (OS.macOS, Architecture.arm64) => 'aarch64-apple-darwin',
      (OS.macOS, Architecture.x64) => 'x86_64-apple-darwin',
      (OS.iOS, Architecture.arm64)
          when code.iOS.targetSdk == IOSSdk.iPhoneSimulator =>
        'aarch64-apple-ios-sim',
      (OS.iOS, Architecture.arm64) => 'aarch64-apple-ios',
      (OS.iOS, Architecture.x64) => 'x86_64-apple-ios',
      (OS.android, Architecture.arm64) => 'aarch64-linux-android',
      (OS.android, Architecture.arm) => 'armv7-linux-androideabi',
      (OS.android, Architecture.x64) => 'x86_64-linux-android',
      (OS.android, Architecture.ia32) => 'i686-linux-android',
      (OS.linux, Architecture.arm64) => 'aarch64-unknown-linux-gnu',
      (OS.linux, Architecture.x64) => 'x86_64-unknown-linux-gnu',
      (OS.windows, Architecture.arm64) => 'aarch64-pc-windows-msvc',
      (OS.windows, Architecture.x64) => 'x86_64-pc-windows-msvc',
      final other => throw BuildError(message: 'no Rust target for $other'),
    };

List<String> _linkerArguments(CodeConfig code) => switch (code.targetOS) {
  // Flutter writes another place into the library, which needs room there.
  OS.macOS || OS.iOS => const [
    '-Wl,-headerpad_max_install_names',
    '-Wl,-install_name,@rpath/lib$_name.dylib',
  ],
  OS.android => [
    '--target=${_androidClang(code.targetArchitecture)}'
        '${code.android.targetNdkApi}',
    // Newer devices have pages of 16 KB.
    '-Wl,-z,max-page-size=16384',
    '-Wl,-z,relro,-z,now',
  ],
  OS.linux => const ['-Wl,-z,relro,-z,now'],
  _ => const [],
};

String _androidClang(Architecture architecture) => switch (architecture) {
  Architecture.arm64 => 'aarch64-linux-android',
  Architecture.arm => 'armv7a-linux-androideabi',
  Architecture.x64 => 'x86_64-linux-android',
  _ => 'i686-linux-android',
};

/// The "stable" of rustup, which tool/use_rust.sh fixes in CI, with the target
/// added if it is missing. Without rustup, whatever Cargo there is: it can build
/// for this computer at least.
Future<(String, List<String>)> _cargo(String target, String cargoHome) async {
  final suffix = Platform.isWindows ? '.exe' : '';
  for (final rustup in ['$cargoHome/bin/rustup$suffix', 'rustup']) {
    final ProcessResult added;
    try {
      added = await Process.run(rustup, [
        'target',
        'add',
        '--toolchain=stable',
        target,
      ]);
    } on ProcessException {
      continue;
    }
    if (added.exitCode != 0) {
      throw BuildError(message: 'rustup failed:\n${added.stderr}');
    }
    return (rustup, ['run', 'stable', 'cargo']);
  }
  try {
    await Process.run('cargo', ['--version']);
  } on ProcessException {
    throw BuildError(message: 'Rust is missing: see CONTRIBUTING.md');
  }
  return ('cargo', <String>[]);
}
