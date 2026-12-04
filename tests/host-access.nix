{
  self,
  testers,
  lib,
  ...
}:
let
  cfg = self.nixosConfigurations.test.config;
  fixturePassword = "host-access-test-fixture";
  fixture =
    client:
    builtins.replaceStrings [ configPlaceholder ] [ fixturePassword ]
      cfg.sops.templates."academy-backend/redis-${client}".content;
  configPlaceholder = cfg.sops.placeholder."academy-backend/redis-password";
in
testers.runNixOSTest {
  name = "academy-host-access";
  nodes.machine = { pkgs, ... }: {
    services.redis.package = cfg.services.redis.package;
    services.redis.servers."" = {
      enable = true;
      inherit (cfg.services.redis.servers."") bind save settings;
      requirePassFile = "/run/redis-fixture-password";
    };
    nix.settings.allowed-users = cfg.nix.settings.allowed-users ++ [ "test-operator" ];
    users.users.test-operator = {
      isNormalUser = true;
      group = "users";
    };
    users.users.cache-client = {
      isSystemUser = true;
      group = "users";
    };
    system.activationScripts.redis-fixture.text = ''
      install -m 0400 -o redis ${pkgs.writeText "redis-fixture-password" fixturePassword} /run/redis-fixture-password
    '';
    environment.systemPackages = [ cfg.services.redis.package ];
    systemd.services = lib.genAttrs [ "skills" "events" "jobs" "challenges" ] (client: {
      after = [ "redis.service" ];
      requires = [ "redis.service" ];
      serviceConfig = {
        Type = "oneshot";
        User = "cache-client";
        EnvironmentFile = [
          (pkgs.writeText "old-cache-config" "REDIS_URL=redis://127.0.0.1:6379/0")
          (pkgs.writeText "redis-${client}-fixture" (fixture client))
        ];
        ExecStart = "${pkgs.python3}/bin/python3 ${pkgs.writeText "redis-auth-probe.py" ''
          import os, socket
          from urllib.parse import urlparse
          urls = [value for name, value in os.environ.items()
                  if name.endswith("_REDIS_URL") or name.startswith("REDIS__")
                  or (name == "REDIS_URL" and "${client}" != "challenges")]
          assert urls
          for value in urls:
              url = urlparse(value)
              assert url.password
              with socket.create_connection((url.hostname, url.port), timeout=5) as sock:
                  stream = sock.makefile("rb")
                  for words in (("AUTH", url.password), ("SELECT", url.path.lstrip("/")), ("PING",)):
                      command = ("*%d\r\n" % len(words)).encode()
                      for word in words:
                          data = word.encode()
                          command += ("$%d\r\n" % len(data)).encode() + data + b"\r\n"
                      sock.sendall(command)
                      assert stream.readline() in (b"+OK\r\n", b"+PONG\r\n")
          print("authenticated cache connections passed")
        ''}";
      };
    });
  };
  testScript = ''
    machine.wait_for_unit("redis.service")
    with subtest("unauthenticated and wrong-password clients are refused"):
        assert "NOAUTH" in machine.succeed("redis-cli PING")
        assert "WRONGPASS" in machine.succeed("REDISCLI_AUTH=wrong-fixture redis-cli --no-auth-warning PING 2>&1")
    with subtest("actual Python and Rust override templates authenticate every cache database"):
        for client in ("skills", "events", "jobs", "challenges"):
            machine.succeed(f"systemctl start {client}.service")
    with subtest("cache cannot be reached through the VM network address"):
        machine.succeed("ss -lnt 'sport = :6379' | grep -F 127.0.0.1:6379")
        machine.succeed("! ss -lnt 'sport = :6379' | grep -E '0.0.0.0:6379|\[::\]:6379'")
    with subtest("administrators and normal operator accounts keep daemon access"):
        machine.succeed("nix --extra-experimental-features nix-command store ping --store daemon")
        machine.succeed("runuser -u test-operator -- nix --extra-experimental-features nix-command store ping --store daemon")
    with subtest("service accounts cannot use the privileged build daemon"):
        machine.fail("runuser -u cache-client -- nix --extra-experimental-features nix-command store ping --store daemon")
  '';
}
