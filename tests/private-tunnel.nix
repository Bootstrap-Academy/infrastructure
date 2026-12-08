{
  self,
  testers,
  lib,
  ...
}:

# Two hosts on a private network: the Sandkasten API is reached only through the tunnel of
# modules/private-tunnel.nix, with a pre-shared key, and nothing of it crosses the network in clear.
# The keys below are test fixtures and protect nothing.
let
  fixtures = {
    sandkasten = {
      privateKey = "uAwu7qcqXYUSrvd4p+r+nU3pC7hpAwaNKeEQkoDDlkU=";
      publicKey = "lxg5SHBryFf5fe0e37yr6HuF8xhRTuvMtVnZo37eWGg=";
      private = "10.23.0.3";
      tunnel = "10.23.2.3";
    };
    prod = {
      privateKey = "IDfyW44D11JX5P9664TfDDNY8w9XN4+lVCWLtTton1c=";
      publicKey = "DPUuaC0hjc5Ha63a0jMqqDnV9WGuvrrpRaoXWMAWths=";
      private = "10.23.0.2";
      tunnel = "10.23.2.2";
    };
  };
  presharedKey = "cndtxhsjLk6DaI5zQlMFE4ZbqcurOPW3SSz4u5cahaw=";
  payload = "tunnel-fixture-payload";

  host = name: peer: extra: { pkgs, ... }: {
    imports = [
      self.inputs.nfnix.nixosModules.default
      ../modules/private-tunnel.nix
      extra
    ];

    networking = {
      useNetworkd = true;
      useDHCP = false;
      firewall.enable = false;
      # Like the Hetzner private network.
      interfaces.eth1.mtu = 1450;
      interfaces.eth1.ipv4.addresses = lib.mkForce [
        {
          address = fixtures.${name}.private;
          prefixLength = 24;
        }
      ];
      # The same layout as hosts/*/firewall.nix: input from the private network goes to its own chain.
      nftables = {
        enable = true;
        flushRuleset = true;
        tables.filter = {
          family = "inet";
          chains.input = {
            type = "filter";
            hook = "input";
            policy = "drop";
            defaultRules.enable = true;
            rules = [ "iifname eth1 jump input_private" ];
          };
          chains.input_private = {
            policy = "drop";
            defaultRules.icmp_pings = true;
            rules = [ "ip saddr ${fixtures.${peer}.private} tcp dport 22 accept" ];
          };
        };
      };
    };

    environment.etc = {
      "private-tunnel/private-key" = {
        text = fixtures.${name}.privateKey;
        mode = "0400";
        user = "systemd-network";
      };
      "private-tunnel/psk-${peer}" = {
        text = presharedKey;
        mode = "0400";
        user = "systemd-network";
      };
    };

    academy.privateTunnel = {
      enable = true;
      address = fixtures.${name}.tunnel;
      privateKeyFile = "/etc/private-tunnel/private-key";
      privateChain = "input_private";
      peers.${peer} = {
        inherit (fixtures.${peer}) publicKey;
        presharedKeyFile = "/etc/private-tunnel/psk-${peer}";
        endpoint = fixtures.${peer}.private;
        address = fixtures.${peer}.tunnel;
      };
    };

    environment.systemPackages = with pkgs; [
      curl
      tcpdump
      wireguard-tools
    ];
  };
in
testers.runNixOSTest {
  name = "academy-private-tunnel";

  nodes.sandkasten = host "sandkasten" "prod" (
    { pkgs, ... }: {
      academy.privateTunnel.allowedTCPPorts = [ 8000 ];

      # Stands in for the Sandkasten API: listens on every address, like services.sandkasten.
      systemd.services.api = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 8000 --bind 0.0.0.0 --directory ${pkgs.writeTextDir "payload" payload}";
      };
    }
  );

  nodes.prod = host "prod" "sandkasten" { };

  testScript = ''
    start_all()
    for m in (sandkasten, prod):
        m.wait_for_unit("systemd-networkd.service")
        m.wait_until_succeeds("ip -4 -br addr show wg-int | grep -q 10.23.2.")
    sandkasten.wait_for_open_port(8000)

    with subtest("the tunnel fits into the private network"):
        for m in (sandkasten, prod):
            m.succeed("ip -o link show wg-int | grep -q 'mtu 1370 '")
        prod.wait_until_succeeds("ping -c1 -W2 -M do -s 1342 ${fixtures.sandkasten.tunnel}", timeout=60)

    with subtest("the API answers through the tunnel"):
        prod.wait_until_succeeds("curl -sf --max-time 5 http://${fixtures.sandkasten.tunnel}:8000/payload | grep -qx ${payload}", timeout=60)

    with subtest("both peers completed a handshake with the pre-shared key"):
        for m, peer in ((sandkasten, "${fixtures.prod.publicKey}"), (prod, "${fixtures.sandkasten.publicKey}")):
            m.succeed(f"wg show wg-int preshared-keys | grep -F '{peer}' | grep -v '(none)'")
            m.succeed(f"wg show wg-int latest-handshakes | grep -F '{peer}' | awk '$2 > 0' | grep -q .")

    with subtest("the API is closed on the private network"):
        prod.fail("curl -sf --max-time 5 http://${fixtures.sandkasten.private}:8000/payload")

    with subtest("the WireGuard port answers only on the private network"):
        sandkasten.succeed("nft list chain inet filter input_private | grep -F 'udp dport 51821 accept'")
        sandkasten.succeed("nft list chain inet filter input_private_tunnel | grep -F 'tcp dport 8000 accept'")

    with subtest("nothing of the API crosses the private network in clear"):
        sandkasten.succeed("systemd-run --unit=capture tcpdump -i eth1 -U -w /tmp/eth1.pcap host ${fixtures.prod.private}")
        sandkasten.wait_until_succeeds("test -e /tmp/eth1.pcap")
        prod.succeed("curl -sf --max-time 5 http://${fixtures.sandkasten.tunnel}:8000/payload | grep -qx ${payload}")
        sandkasten.succeed("sleep 1; systemctl stop capture.service")
        sandkasten.succeed("tcpdump -r /tmp/eth1.pcap -nn 'udp port 51821' | grep -q .")
        sandkasten.fail("grep -a -q -F ${payload} /tmp/eth1.pcap")
        sandkasten.fail("tcpdump -r /tmp/eth1.pcap -nn 'tcp port 8000' | grep -q .")
  '';
}
