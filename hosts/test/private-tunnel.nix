{
  config,
  env,
  lib,
  ...
}:

# challenges reaches the Sandkasten API through the tunnel of modules/private-tunnel.nix.
let
  secret = name: config.sops.secrets."wireguard/private-tunnel/${name}".path;
in

{
  academy.privateTunnel = {
    enable = true;
    inherit (env.tunnel.test) address;
    privateKeyFile = secret "private-key";
    privateChain = "input_internal";
    peers.sandkasten = {
      inherit (env.tunnel.sandkasten) publicKey address;
      presharedKeyFile = secret "psk/sandkasten";
      endpoint = env.host.sandkasten;
    };
  };

  sops.secrets = lib.genAttrs [
    "wireguard/private-tunnel/private-key"
    "wireguard/private-tunnel/psk/sandkasten"
  ] (lib.const { owner = "systemd-network"; });
}
