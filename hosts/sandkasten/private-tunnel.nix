{
  config,
  env,
  lib,
  ...
}:

# The API is served to prod and test through the tunnel of modules/private-tunnel.nix.
let
  peers = [
    "prod"
    "test"
  ];
  secret = name: config.sops.secrets."wireguard/private-tunnel/${name}".path;
in

{
  academy.privateTunnel = {
    enable = true;
    inherit (env.tunnel.sandkasten) address;
    privateKeyFile = secret "private-key";
    privateChain = "input_private";
    allowedTCPPorts = [ config.services.sandkasten.settings.port ];
    peers = lib.genAttrs peers (name: {
      inherit (env.tunnel.${name}) publicKey address;
      presharedKeyFile = secret "psk/${name}";
      endpoint = env.host.${name};
    });
  };

  sops.secrets = lib.genAttrs (
    [ "wireguard/private-tunnel/private-key" ]
    ++ map (name: "wireguard/private-tunnel/psk/${name}") peers
  ) (lib.const { owner = "systemd-network"; });
}
