# Delta Launcher — alpha development

This branch bootstraps a **native iOS** fork of Angel Aura Amethyst for the
Cobblemon Delta modpack. It is not yet a functional Cobblemon installer.

## What is implemented

- App display name `Delta Launcher` and bundle identifier `com.nova2011dev.deltalauncher` in `Natives/Info.plist`.
- `Delta/profile.json` documents the intended Minecraft/Fabric/Java target and
  the proposed iPhone 15 performance baseline. **The app does not yet read it.**
- Experimental GitHub-hosted macOS workflow `delta-ios.yml` to attempt to
  produce an unsigned IPA, avoiding the upstream workflow's custom runner names.

## First build

1. Review and merge this pull request.
2. Go to **Actions > Delta Launcher iOS experimental build > Run workflow**.
3. Inspect job logs. A successful job should upload the
   `delta-launcher-ios-experimental-ipa` artifact.
4. Download the archive, extract the IPA and sideload via SideStore.

The build is experimental; the inherited Makefile depends on third-party
libraries, runtime archives, Apple SDK tools, and old patches that may fail on
hosted macOS. The unsigned IPA must be signed by SideStore before installation.
No successful build or iOS 27.2.1 JIT operation has been verified.

## Major outstanding work

1. Get a reproducible unmodified iOS build and log failures.
2. Ensure SideStore-signed entitlement/JIT compatibility on target iOS.
3. Implement a verified Modrinth modpack installer (manifest and file hashes).
4. Add Fabric profile setup, Java 21 selection and touchscreen presets.
5. Validate performance and mod compatibility on iPhone 15.

Do not treat the modpack slug or server address in `Delta/profile.json`
as verified installation metadata. Resolve and validate manifests dynamically.
