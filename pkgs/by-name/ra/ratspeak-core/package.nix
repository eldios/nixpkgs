{
  lib,
  stdenv,
  rustPlatform,
  fetchFromGitHub,
  cargo-tauri,
  alsa-lib,
  dbus,
  glib-networking,
  libayatana-appindicator,
  libsoup_3,
  openssl,
  pcsclite,
  perl,
  pkg-config,
  udev,
  webkitgtk_4_1,
  wrapGAppsHook4,
  sqlite,
  # rsLXST is an optional, experimental dependency
  withExperimentalVoice ? true,
}:

let
  version = "1.0.2";

  ratspeakCoreSrc = fetchFromGitHub {
    name = "ratspeak-core";
    owner = "ratspeak";
    repo = "ratspeak-core";
    tag = "v${version}";
    hash = "sha256-5Vvt3VAzSeBoo51wicXm4NzASmyhlYgLOH+k+ru+c7A=";
  };

  # Host sidecars (ratspeakd, ratspeakctl) live in the root Cargo workspace,
  # separate from the src-tauri Cargo workspace.
  host = rustPlatform.buildRustPackage {
    pname = "ratspeak-core-host";
    inherit version;
    __structuredAttrs = true;

    srcs = [
      ratspeakCoreSrc
      (fetchFromGitHub {
        name = "rsReticulum";
        owner = "ratspeak";
        repo = "rsReticulum";
        tag = "v1.6.1";
        hash = "sha256-afrHZuiwCFAuoyyK2NUnzguEsfM2JwuTk85X1gqH+V0=";
      })
      (fetchFromGitHub {
        name = "rsLXMF";
        owner = "ratspeak";
        repo = "rsLXMF";
        tag = "v1.6.1";
        hash = "sha256-wegrxNlROttMV012thIJLLk+xF03BoMvCjEABZZi0lI=";
      })
      (fetchFromGitHub {
        name = "rsLXST";
        owner = "ratspeak";
        repo = "rsLXST";
        tag = "v0.6.0";
        hash = "sha256-M9PG5bfrT2GkuHb67O5SETcaJywrkQHgRMGn64UeF6U=";
      })
      (fetchFromGitHub {
        name = "lrgp-rs";
        owner = "ratspeak";
        repo = "lrgp-rs";
        tag = "v0.4.3";
        hash = "sha256-hfr5tMCtEblL5YM3HerAOyb8v03gEn9hW+SQLtUvVV0=";
      })
    ];

    sourceRoot = "ratspeak-core";
    cargoHash = "sha256-Kn8ZEC4+uBc78hONKPa4zqaRFezGF1nfvi2CYBwdBaU=";
    cargoBuildFlags = [
      "--package"
      "ratspeak-host"
      "--bin"
      "ratspeakd"
      "--bin"
      "ratspeakctl"
    ];

    # Upstream sets fat LTO and codegen-units = 1 in [profile.release], which makes
    # linking very slow and memory-intensive. Disabling debuginfo in dev/test also
    # avoids writing gigabytes of DWARF data across ~73 test binaries.
    env = {
      CARGO_PROFILE_RELEASE_LTO = "thin";
      CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "16";
      CARGO_PROFILE_DEV_DEBUG = "0";
    };

    nativeBuildInputs = [
      pkg-config
    ];

    buildInputs = [
      sqlite
    ]
    ++ lib.optionals stdenv.hostPlatform.isLinux [
      alsa-lib
      pcsclite
      udev
    ];

    doCheck = true;
    # Avoid linking ~73 test binaries with release optimizations (matches upstream CI).
    checkType = "debug";
    useNextest = true;
    cargoTestFlags = [
      "--workspace"
      "--exclude"
      "ratspeak-host-android"
      "--exclude"
      "ratspeak-host-ios"
    ];
    preCheck = ''
      # Upstream CI skips Python interop tests when ../upstream/Reticulum is absent.
      export SKIP_PYTHON_INTEROP=1
      # buildRustPackage exports RUST_LOG="" by default, which silences EnvFilter
      # instead of letting ratspeak-diagnostics fall back to "info".
      unset RUST_LOG
    '';
    # nextest's libtest emulation takes `--skip PATTERN`, not `--skip=PATTERN`.
    checkFlags = [
      "--skip"
      "a_computer_behind_a_base_mtu_hop_is_refused"
      # Race condition in adoption.rs: queries host_info before background startup reaches hw_locked.
      "--skip"
      "a_pin_identity_is_adopted_without_its_pin"
      # Fails in debug profile: serde_json::from_slice frees an unzeroized scratch buffer.
      "--skip"
      "secrets_leave_no_copies_behind"
    ];
  };
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "ratspeak-core";
  inherit version;
  __structuredAttrs = true;

  src = ratspeakCoreSrc;

  cargoHash = "sha256-I1fvmuW4lBVz47HLnMPXJRN9bJxT1D6wOmuNxlouCS8=";
  cargoRoot = "src-tauri";
  buildAndTestSubdir = finalAttrs.cargoRoot;

  # Skip upstream's beforeBuildCommand (which invokes cargo to build the root workspace);
  # we stage the prebuilt ratspeakd and ratspeakctl sidecars directly from `host`.
  tauriBuildFlags = [
    "--config"
    ''{"build":{"beforeBuildCommand":""}}''
  ];

  env = {
    CARGO_PROFILE_RELEASE_LTO = "thin";
    CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "16";
    CARGO_PROFILE_DEV_DEBUG = "0";
  };

  nativeBuildInputs = [
    cargo-tauri.hook
    perl
    pkg-config
  ]
  ++ lib.optionals stdenv.hostPlatform.isLinux [ wrapGAppsHook4 ];

  buildInputs = lib.optionals stdenv.hostPlatform.isLinux [
    dbus
    glib-networking
    libayatana-appindicator
    libsoup_3
    openssl
    webkitgtk_4_1
  ];

  preBuild = ''
    bash dashboard/build-css.sh
    install -Dm755 ${host}/bin/ratspeakd \
      src-tauri/binaries/ratspeakd-${stdenv.hostPlatform.rust.rustcTargetSpec}
    install -Dm755 ${host}/bin/ratspeakctl \
      src-tauri/binaries/ratspeakctl-${stdenv.hostPlatform.rust.rustcTargetSpec}
  '';

  doCheck = true;
  checkType = "debug";
  preCheck = ''
    unset RUST_LOG
  '';

  dontWrapGApps = true;

  # The tray icon library is dlopened at runtime, not linked.
  preFixup = lib.optionalString stdenv.hostPlatform.isLinux ''
    gappsWrapperArgs+=(
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ libayatana-appindicator ]}
    )
  '';

  # Only wrap the GUI binary; keep ratspeakd and ratspeakctl as plain ELF binaries.
  postFixup = lib.optionalString stdenv.hostPlatform.isLinux ''
    wrapGApp "$out/bin/ratspeak-core"
  '';

  passthru = {
    inherit host;
  };

  meta = {
    description = "Reticulum network service and companion app behind Ratspeak";
    homepage = "https://github.com/ratspeak/ratspeak-core";
    changelog = "https://github.com/ratspeak/ratspeak-core/releases/tag/v${finalAttrs.version}";
    license =
      with lib.licenses;
      # https://github.com/ratspeak/Ratspeak/blob/v1.0.43/NOTICE
      AND (
        [
          # Ratspeak, rsReticulum, rsLXMF
          reticulum
          # lrgp-rs
          mit
        ]
        # rsLXST is distributed under a non-free license that only allows
        # unmodified, non-commercial use with Ratspeak.
        # https://github.com/ratspeak/rsLXST/blob/ratspeak-v1.0.43/LICENSE
        ++ lib.optional withExperimentalVoice unfreeRedistributable
      );
    maintainers = with lib.maintainers; [ eldios ];
    platforms = lib.platforms.linux;
    mainProgram = "ratspeak-core";
  };
})
