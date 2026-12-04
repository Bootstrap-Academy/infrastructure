{
  config,
  env,
  lib,
  nixpkgs-glitchtip,
  pkgs-glitchtip,
  ...
}:

let
  port = 8100;
  domain = "glitchtip.bootstrap.academy";
in

{
  disabledModules = [ "services/web-apps/glitchtip.nix" ];
  imports = [ "${nixpkgs-glitchtip}/nixos/modules/services/web-apps/glitchtip.nix" ];

  nixpkgs.overlays = [ (final: prev: { inherit (pkgs-glitchtip) glitchtip; }) ];

  services.glitchtip = {
    enable = true;
    environmentFiles = [ config.sops.templates."glitchtip/environment".path ];
    settings = {
      GRANIAN_PORT = port;
      GLITCHTIP_DOMAIN = "https://${domain}";
      DEFAULT_FROM_EMAIL = "glitchtip@the-morpheus.de";
      ENABLE_USER_REGISTRATION = false;
      ENABLE_ORGANIZATION_CREATION = false;
      # Error reports are deleted after 90 days, as stated in the privacy notice.
      GLITCHTIP_RETENTION_DAYS = 90;
      GLITCHTIP_UPTIME_ALLOW_PRIVATE_IPS = true;
    };
  };

  # GlitchTip connects over the local socket with peer authentication; its role needs no password.
  systemd.services.postgresql-setup.script = lib.mkAfter ''
    psql -tAc 'ALTER ROLE glitchtip PASSWORD NULL'
  '';

  services.nginx.virtualHosts.${domain} = {
    forceSSL = true;
    enableACME = true;
    allow = env.wg.admins ++ [ env.net.hosts ];
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString port}/";
      proxyWebsockets = true;
    };
  };

  sops = {
    secrets = {
      "glitchtip/secret-key" = { };
      "glitchtip/smtp-password" = { };
    };
    templates."glitchtip/environment".content = ''
      SECRET_KEY=${config.sops.placeholder."glitchtip/secret-key"}
      EMAIL_URL=smtp+tls://glitchtip@the-morpheus.de:${
        config.sops.placeholder."glitchtip/smtp-password"
      }@mail.your-server.de:587
    '';
  };
}
