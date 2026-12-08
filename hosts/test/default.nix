{
  config,
  env,
  lib,
  ...
}:

{
  imports = [
    ./backend
    ./firewall.nix
    ./private-tunnel.nix
    ./sandbox.nix
    ./time-source.nix
  ];

  academy.backend.redisAuthentication = {
    enable = true;
    sopsFile = ./redis-auth.yml;
  };

  # Keep administrator and normal login accounts, including trusted automation.
  # Service accounts cannot use the privileged daemon to run host-network builds.
  nix.settings.allowed-users = lib.unique (
    config.nix.settings.trusted-users
    ++ [ "@wheel" ]
    ++ lib.optional (config.users.groups ? nix-users) "@nix-users"
    ++ builtins.attrNames (lib.filterAttrs (_: user: user.isNormalUser) config.users.users)
  );

  # Test services and maintenance timers use their normal startup after reboot.
  academy.releaseHold = false;

  monitoring.alerting = {
    enable = true;
    probes = {
      api = {
        url = "https://api.test.bootstrap.academy/health";
        module = "database";
      };
      skills.url = "https://api.test.bootstrap.academy/skills/skilltree";
      challenges.url = "https://api.test.bootstrap.academy/challenges/openapi.json";
      frontend.url = "https://test.bootstrap.academy/";
    };
  };
  environment.persistence."/persistent/data".directories = [
    "/var/lib/prometheus2"
    "/var/lib/alertmanager"
    "/var/lib/academy-backup-metrics"
  ];

  filesystems.defaultLayout = true;

  networking.networks = {
    public = {
      dev = "enp1s0";
      ip4 = "49.13.123.1";
      ip6 = "2a01:4f8:c013:5e5f::";
    };
    private.internal = {
      dev = "enp7s0";
      ip4 = env.host.test;
    };
  };

  deploy-sh.buildHost = "root@${env.host.prod}";
  deploy-sh.buildCache = "/persistent/cache/deploy-sh/test";

  users.users.root.openssh.authorizedKeys.keys = [ env.ssh-key.prod ];

  # All SSH clients of this host speak hybrid post-quantum key exchange (modules/ssh.nix).
  academy.ssh.postQuantumOnly = true;

  backup.targets = {
    box = {
      repository = "sftp://u381435@u381435.your-storagebox.de:23/backups/test";
      repositoryPasswordFile = config.sops.secrets."backup/box/repository-password".path;
      sshKeyFile = config.sops.secrets."ssh/private-key".path;
    };
  };

  sops = {
    # Post-quantum (ML-KEM-768 + X25519) host identity for this host's SOPS files.
    # age recipients derived from the ed25519 host key are X25519 only.
    age.keyFile = "/persistent/cache/sops-nix/age-pq-key.txt";
    secrets = {
      "ssh/private-key".path = "/root/.ssh/id_ed25519";
      "backup/box/repository-password" = { };
    };
  };
}
