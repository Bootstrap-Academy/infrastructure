{ pkgs, ... }:

{
  boot.loader = {
    grub.enable = true;
    timeout = 2;
  };

  console.enable = false;

  # Newest kernel series of the nixpkgs input: it follows the channel with every nixpkgs update, including the move to
  # the next series when the current one reaches its end of life upstream (7.2 did, nixos-26.05 no longer has it).
  boot.kernelPackages = pkgs.linuxPackages_latest;

  security.lockKernelModules = true;
}
