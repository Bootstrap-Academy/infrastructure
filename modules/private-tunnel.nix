{
  config,
  lib,
  pkgs,
  ...
}:

# WireGuard between the hosts on the Hetzner private network. Services that talk plain HTTP across
# that network (the Sandkasten API) are reached through this tunnel instead. Every peer pair has its
# own pre-shared key, so a recording of the tunnel stays closed even if X25519 falls later.
# Key material comes from the host (sops); this module only takes the file paths.

let
  cfg = config.academy.privateTunnel;
  inherit (lib) types mkOption;
in

{
  options.academy.privateTunnel = {
    enable = lib.mkEnableOption "the WireGuard tunnel to other hosts on the private network";

    interface = mkOption {
      type = types.str;
      default = "wg-int";
      description = "Name of the WireGuard interface.";
    };

    address = mkOption {
      type = types.str;
      description = "Tunnel address of this host (without prefix length).";
    };

    prefixLength = mkOption {
      type = types.ints.between 8 32;
      default = 24;
    };

    port = mkOption {
      type = types.port;
      default = 51821;
      description = "UDP port WireGuard listens on, reachable only from the peers over the private network.";
    };

    mtu = mkOption {
      type = types.ints.positive;
      # The Hetzner private network carries 1450 bytes; WireGuard needs up to 80 of them.
      default = 1370;
    };

    privateKeyFile = mkOption {
      type = types.str;
      description = "File with this host's WireGuard private key (readable by systemd-network).";
    };

    privateChain = mkOption {
      type = types.str;
      description = "nftables chain of the filter table that handles input from the private network.";
    };

    allowedTCPPorts = mkOption {
      type = types.listOf types.port;
      default = [ ];
      description = "TCP ports this host serves to its peers inside the tunnel.";
    };

    peers = mkOption {
      default = { };
      type = types.attrsOf (
        types.submodule {
          options = {
            publicKey = mkOption { type = types.str; };
            presharedKeyFile = mkOption {
              type = types.str;
              description = "File with the pre-shared key of this pair (readable by systemd-network).";
            };
            endpoint = mkOption {
              type = types.str;
              description = "Private network address of the peer.";
            };
            address = mkOption {
              type = types.str;
              description = "Tunnel address of the peer.";
            };
          };
        }
      );
    };
  };

  config = lib.mkIf cfg.enable {
    # wg show for handshakes and pre-shared keys
    environment.systemPackages = [ pkgs.wireguard-tools ];

    systemd.network = {
      netdevs."60-${cfg.interface}" = {
        netdevConfig = {
          Kind = "wireguard";
          Name = cfg.interface;
          MTUBytes = toString cfg.mtu;
        };
        wireguardConfig = {
          PrivateKeyFile = cfg.privateKeyFile;
          ListenPort = cfg.port;
        };
        wireguardPeers = lib.mapAttrsToList (_: peer: {
          PublicKey = peer.publicKey;
          PresharedKeyFile = peer.presharedKeyFile;
          Endpoint = "${peer.endpoint}:${toString cfg.port}";
          AllowedIPs = [ "${peer.address}/32" ];
        }) cfg.peers;
      };
      networks."60-${cfg.interface}" = {
        matchConfig.Name = cfg.interface;
        address = [ "${cfg.address}/${toString cfg.prefixLength}" ];
        # The private network is up without the tunnel; boot and SSH never wait for it.
        linkConfig.RequiredForOnline = "no";
      };
    };

    networking.nftables.tables.filter.chains =
      let
        endpoints = lib.concatStringsSep ", " (lib.mapAttrsToList (_: p: p.endpoint) cfg.peers);
        addresses = lib.concatStringsSep ", " (lib.mapAttrsToList (_: p: p.address) cfg.peers);
        ports = lib.concatMapStringsSep ", " toString cfg.allowedTCPPorts;
      in
      {
        input.rules = [ "iifname ${cfg.interface} jump input_private_tunnel" ];

        ${cfg.privateChain}.rules = lib.optional (
          cfg.peers != { }
        ) "ip saddr { ${endpoints} } udp dport ${toString cfg.port} accept";

        input_private_tunnel = {
          policy = "drop";
          defaultRules.icmp_pings = true;
          rules = lib.optional (
            cfg.peers != { } && cfg.allowedTCPPorts != [ ]
          ) "ip saddr { ${addresses} } tcp dport { ${ports} } accept";
        };
      };
  };
}
