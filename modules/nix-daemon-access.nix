{ config, lib, ... }:

{
  options.academy.nixDaemonAccess.restrict = lib.mkEnableOption "limiting the Nix daemon to administrators and normal login accounts";

  # Keep administrator and normal login accounts, including trusted automation.
  # Service accounts cannot use the privileged daemon to run host-network builds.
  config.nix.settings.allowed-users = lib.mkIf config.academy.nixDaemonAccess.restrict (
    lib.unique (
      config.nix.settings.trusted-users
      ++ [ "@wheel" ]
      ++ lib.optional (config.users.groups ? nix-users) "@nix-users"
      ++ builtins.attrNames (lib.filterAttrs (_: user: user.isNormalUser) config.users.users)
    )
  );
}
