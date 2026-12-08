{ env, ... }:

{
  imports = [
    ./firewall.nix
    ./private-tunnel.nix
    ./sandkasten.nix
    ./time-client.nix
  ];

  filesystems.defaultLayout = true;

  networking.networks = {
    private.internal = {
      dev = "enp7s0";
      ip4 = env.host.sandkasten;
    };
  };

  deploy-sh.buildHost = "root@${env.host.prod}";
  deploy-sh.buildCache = "/persistent/cache/deploy-sh/sandkasten";

  users.users.root.openssh.authorizedKeys.keys = [ env.ssh-key.prod ];

  # All SSH clients of this host speak hybrid post-quantum key exchange (modules/ssh.nix).
  academy.ssh.postQuantumOnly = true;

  # Post-quantum (ML-KEM-768 + X25519) host identity for this host's SOPS file.
  # age recipients derived from the ed25519 host key are X25519 only.
  sops.age.keyFile = "/persistent/cache/sops-nix/age-pq-key.txt";
}
