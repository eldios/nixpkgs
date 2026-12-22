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
  ratspeak-core,
  # rsLXST is an optional, experimental dependency
  withExperimentalVoice ? true,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "ratspeak";
  version = "2.0.2";
  __structuredAttrs = true;

  srcs = [
    (fetchFromGitHub {
      name = "ratspeak";
      owner = "ratspeak";
      repo = "Ratspeak";
      tag = "v${finalAttrs.version}";
      hash = "sha256-iu5bXZz7j+Vqe1hGJuXtzYUIf0spkvwjb+LGYoEwfjM=";
    })
    ratspeak-core.src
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

  sourceRoot = "ratspeak";

  cargoHash = "sha256-YwrV5Z7tJvSUS0iQ5R8uf4i98gAiPu3pgIje7allWRs=";
  cargoRoot = "src-tauri";
  buildAndTestSubdir = finalAttrs.cargoRoot;
  buildNoDefaultFeatures = !withExperimentalVoice;

  nativeBuildInputs = [
    cargo-tauri.hook
    perl
    pkg-config
  ]
  ++ lib.optionals stdenv.hostPlatform.isLinux [ wrapGAppsHook4 ];

  buildInputs = [
    sqlite
  ]
  ++ lib.optionals stdenv.hostPlatform.isLinux [
    alsa-lib
    dbus
    glib-networking
    libayatana-appindicator
    libsoup_3
    openssl
    pcsclite
    udev
    webkitgtk_4_1
  ];

  # The dashboard ships modular CSS; the app serves the concatenated file.
  preBuild = ''
    bash dashboard/build-css.sh
  '';

  # The tray icon library is dlopened at runtime, not linked.
  preFixup = lib.optionalString stdenv.hostPlatform.isLinux ''
    gappsWrapperArgs+=(
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ libayatana-appindicator ]}
      --prefix PATH : ${lib.makeBinPath [ ratspeak-core ]}
      --set-default RATSPEAK_CORE_APP ${lib.getExe ratspeak-core}
    )
  '';

  checkFlags = [
    "--skip=standalone_lock::tests::the_own_host_never_starts_on_a_claimed_profile_or_beside_the_service"
    "--skip=standalone_lock::tests::the_own_hosts_lock_and_the_hand_over_services_exclude_each_other"
  ];

  passthru.updateScript = ./update.sh;

  meta = {
    description = "Reticulum and LXMF client with messaging, file sharing, voice calls and LoRa support";
    homepage = "https://github.com/ratspeak/Ratspeak";
    changelog = "https://github.com/ratspeak/Ratspeak/releases/tag/v${finalAttrs.version}";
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
    mainProgram = "ratspeak";
  };
})
