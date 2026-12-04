{ config, lib, ... }:

let
  # Hybrid post-quantum key exchange: ML-KEM-768 or Streamlined NTRU Prime, each combined with X25519.
  # OpenSSH offers sntrup761x25519 since 8.5 (default since 9.0) and mlkem768x25519 since 9.9 (default since 10.0).
  postQuantumKex = [
    "mlkem768x25519-sha256"
    "sntrup761x25519-sha512"
    "sntrup761x25519-sha512@openssh.com"
  ];
in

{
  options.academy.ssh.postQuantumOnly = lib.mkEnableOption ''
    only hybrid post-quantum key exchange for SSH, both in sshd and for outgoing connections.
    Every client of the host has to offer one of these methods; the classical fallback
    (curve25519, diffie-hellman-group-exchange) is gone'';

  config = {
    services.openssh = {
      enable = true;
      settings = {
        PermitRootLogin = "prohibit-password";
        PasswordAuthentication = false;
        KexAlgorithms = lib.mkIf config.academy.ssh.postQuantumOnly postQuantumKex;
      };
      hostKeys = [
        {
          type = "ed25519";
          path = "/persistent/cache/ssh/ssh_host_ed25519_key";
        }
      ];
    };

    programs.ssh.kexAlgorithms = lib.mkIf config.academy.ssh.postQuantumOnly postQuantumKex;

    users.users.root.openssh.authorizedKeys.keys = [
      # defelo
      "cert-authority ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICwW+Q4ZyT5JZvXAJrD3rPuz2nsK8J7WBiSW3R+wkvOT"

      # morpheus
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGsM09VM6wMeueptPFsg18UoswaXAzRR5PdO0Z8ML6Gd"

      # nico
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIE2k27mRS2MmZ+b0QqF7eGonD8pEQE3lqFTLUHkUDK3X"
    ];

    programs.ssh.knownHosts = {
      "u381435.your-storagebox.de".publicKey =
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIICf9svRenC/PLKIL9nk6K/pxQgoiFC41wTNvoIncOxs";
    };
  };
}
