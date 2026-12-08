{
  net = {
    internal = "10.23.0.0/23";
    hosts = "10.23.0.0/24";
    wg = "10.23.1.0/24";
  };

  host = {
    prod = "10.23.0.2";
    sandkasten = "10.23.0.3";
    test = "10.23.0.4";
  };

  wg = rec {
    defelo = "10.23.1.2";
    nico-p14s = "10.23.1.3";
    nico-prod = "10.23.1.4";
    morpheus = "10.23.1.5";

    admins = [
      defelo
      nico-p14s
      nico-prod
      morpheus
    ];
  };

  # WireGuard between the hosts over the private network (modules/private-tunnel.nix).
  tunnel = {
    prod = {
      address = "10.23.2.2";
      publicKey = "UswpZkWUP9wKNMfQpQUt5fdMPJr8nNaoF3dLs+sDIWk=";
    };
    sandkasten = {
      address = "10.23.2.3";
      publicKey = "DxkPYAibNezYarhFQG1Z1uuAQLQeD5Iz9avvCBVtbxY=";
    };
    test = {
      address = "10.23.2.4";
      publicKey = "MmQSWGmBK0JA9psxbVWFwv8Znh6KKDHLJ01APpHcYCQ=";
    };
  };

  ssh-key = {
    prod = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINO51jmJDWrG6eDLk7l0bEw4154r0jnvPyqug2aAMv4M";
  };
}
