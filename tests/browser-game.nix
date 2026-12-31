{ self }:

let
  # The deployed Nginx with the evaluated locations of Test, on its native architecture.
  pkgs = self.nixosConfigurations.test.pkgs;
  cfg = self.nixosConfigurations.test.config;
  nginx = cfg.services.nginx.package;
  vhost = cfg.services.nginx.virtualHosts.${cfg.academy.backend.domain};
  fixture = pkgs.writeText "browser-game.json" (
    builtins.toJSON {
      http =
        builtins.replaceStrings [ "/var/log/nginx" ] [ "@RUNTIME@" ]
          cfg.services.nginx.appendHttpConfig;
      server = vhost.extraConfig;
      redirect = vhost.locations."= /spiel".return;
      game = vhost.locations."^~ /spiel/".extraConfig;
      raw = vhost.locations."= /_spiel-raw".extraConfig;
      packed = vhost.locations."= /_spiel-packed".extraConfig;
    }
  );
in
# Only Test serves the game.
assert !self.nixosConfigurations.prod.config.academy.backend.browserGame.enable;
pkgs.runCommand "browser-game-tests"
  {
    nativeBuildInputs = [
      (pkgs.python3.withPackages (p: [ p.brotli ]))
      pkgs.openssl
    ];
  }
  ''
    python ${../scripts/test-browser-game.py} \
      --nginx ${nginx}/bin/nginx --mime-types ${nginx}/conf/mime.types \
      --fixture ${fixture} --output "$out"
  ''
