{ config, lib, pkgs, modulesPath, ... }:

{
  # Enables: config.system.build.sdImage
  imports = [
    (modulesPath + "/installer/sd-card/sd-image-aarch64.nix")
  ];

  # Nixpkgs removed `linuxPackages_rpi4` on 2026-09-18 and `nixos-hardware`
  # builds the vendor RPi kernel directly (uncached on cache.nixos.org).
  # Use the mainline NixOS kernel, which has full BCM2711/Pi 4 headless
  # support and is binary-cached (including ZFS modules) on cache.nixos.org.
  boot.kernelPackages = pkgs.linuxPackages;

  # `sd-image-aarch64.nix` enables `hardware.enableAllHardware`, which pulls in a
  # broad set of initrd modules. Allow missing modules to avoid failing builds.
  boot.initrd.allowMissingModules = true;

  # Quality-of-life for headless boot
  services.openssh.enable = true;

  # Optional: don’t compress; faster builds
  sdImage.compressImage = false;

  # Optional: a touch more room before first boot expand (still expands on first boot)
  image.baseName = "nixos-${config.networking.hostName}";
}
