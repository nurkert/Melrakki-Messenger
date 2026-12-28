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
  final archiver = switch (code.targetOS) {
    OS.android || OS.linux => code.cCompiler?.archiver.toFilePath(),
    _ => null,
  };
  final cName = target.replaceAll('-', '_');
  final targetName = cName.toUpperCase();
  final rust = await _rust(target, sources, cargoHome);
  final result = await Process.run(
    rust.cargo,
    [
      'build',
      '--release',
      '--locked',
      '--lib',
      '--manifest-path=${sources.resolve('Cargo.toml').toFilePath()}',
      '--target=$target',
      '--target-dir=${work.toFilePath()}',
    ],
    environment: {
      // Another one may come first on the PATH, such as that of Homebrew.
      'RUSTC': ?rust.rustc,
      'CARGO_ENCODED_RUSTFLAGS': flags.join('\x1f'),
      if (compiler != null) 'CARGO_TARGET_${targetName}_LINKER': compiler,
      // AWS-LC is written in C. Never the one that some system may have: the
      // version is part of Cargo.lock.
      'AWS_LC_SYS_USE_SYSTEM': '0',
      if (compiler != null) 'CC_$cName': compiler,
      if (archiver != null) 'AR_$cName': archiver,
      if (code.targetOS == OS.android)
        'CFLAGS_$cName':
            '--target=${_androidClang(code.targetArchitecture)}'
            '${code.android.targetNdkApi}',
      if (code.targetOS == OS.macOS) ...{
        'MACOSX_DEPLOYMENT_TARGET': _version(code.macOS.deploymentVersion),
        // Below Xcode the compiler of its toolchain comes first on the PATH,
        // and that one finds no header of the system by itself.
        'SDKROOT': await _macSdk(),
      },
      if (code.targetOS == OS.iOS)
        'IPHONEOS_DEPLOYMENT_TARGET': _version(code.iOS.deploymentVersion),
    },
  );
  if (result.exitCode != 0) {
    final hint = rust.rustc == null ? '\n$_needsRustup' : '';
    throw BuildError(message: 'cargo failed:\n${result.stderr}$hint');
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
    sources.resolve('rust-toolchain.toml'),
    for (final file in Directory.fromUri(sources.resolve('src/')).listSync())
      file.uri,
  ]);
});

Future<String> _macSdk() async {
  final result = await Process.run('/usr/bin/xcrun', [
    '--sdk',
    'macosx',
    '--show-sdk-path',
  ]);
  final path = '${result.stdout}'.trim();
  if (result.exitCode != 0 || path.isEmpty) {
    throw BuildError(message: 'no SDK for macOS:\n${result.stderr}');
  }
  return path;
}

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

const _needsRustup =
    'The library that reads mails needs rustup, which fetches the right '
    'version of Rust: https://rustup.rs and CONTRIBUTING.md';

typedef _Rust = ({String cargo, String? rustc});

/// The version of native/rust-toolchain.toml from rustup, which loads it and
/// [target] once if they are missing. Without rustup, whatever Cargo there is:
/// that can build for this computer at least.
Future<_Rust> _rust(String target, Uri sources, String cargoHome) async {
  final version = RegExp(r'^channel = "([\d.]+)"$', multiLine: true).firstMatch(
    File.fromUri(sources.resolve('rust-toolchain.toml')).readAsStringSync(),
  )![1]!;
  final suffix = Platform.isWindows ? '.exe' : '';
  for (final rustup in ['$cargoHome/bin/rustup$suffix', 'rustup']) {
    var said = '';
    Future<String?> ask(List<String> arguments) async {
      final result = await Process.run(rustup, arguments);
      said = '${result.stderr}'.trim();
      return result.exitCode == 0 ? '${result.stdout}'.trim() : null;
    }

    Future<String?> which(String tool) =>
        ask(['which', '--toolchain=$version', tool]);
    try {
      final installed = await ask([
        'target',
        'list',
        '--toolchain=$version',
        '--installed',
      ]);
      if (!(installed?.split(RegExp(r'\s+')).contains(target) ?? false)) {
        final loaded = await ask([
          'toolchain',
          'install',
          version,
          '--profile=minimal',
          '--no-self-update',
          '--target=$target',
        ]);
        if (loaded == null) {
          throw InfraError(
            message:
                'rustup could not load Rust $version for $target. That needs a '
                'connection, once.\n$said',
          );
        }
      }
      final (cargo, rustc) = (await which('cargo'), await which('rustc'));
      if (cargo == null || rustc == null) {
        throw InfraError(message: 'Rust $version is incomplete.\n$said');
      }
      return (cargo: cargo, rustc: rustc);
    } on ProcessException {
      continue;
    }
  }
  try {
    await Process.run('cargo', ['--version']);
  } on ProcessException {
    throw BuildError(message: _needsRustup);
  }
  return (cargo: 'cargo', rustc: null);
}
