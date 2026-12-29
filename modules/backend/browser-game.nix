{ config, lib, ... }:

let
  cfg = config.academy.backend.browserGame;
  # What the browser build of Unreal Engine 5.9 asks of a server: an isolated page (COOP, COEP, CORP), the types
  # below, raw bytes with 206 for ranges, no compression on the fly, and revalidation of every URL. Its service
  # worker (sw.js) does the versioning by the SHA-1 of each file.
  # No header of the API reaches the game, and none of these reaches another path of the host.
  # HTTP/3 sends at most 64 KiB of a stream per round trip here (http3_stream_buffer_size), so the 27 MB module took
  # 16 to 21 seconds against half a second over HTTP/2. A larger buffer costs memory for every path of the host, so
  # the game sends browsers to HTTP/2 instead; the next answer of the API offers HTTP/3 again.
  headers = ''
    limit_except GET { deny all; }
    add_header_inherit off;
    more_clear_headers "Access-Control-Allow-Origin" "Access-Control-Allow-Headers" "Access-Control-Allow-Methods";
    more_set_headers "Cross-Origin-Opener-Policy: same-origin";
    more_set_headers "Cross-Origin-Embedder-Policy: require-corp";
    more_set_headers "Cross-Origin-Resource-Policy: same-origin";
    more_set_headers "Cache-Control: no-cache";
    more_set_headers "X-Robots-Tag: noindex";
    more_set_headers "X-Content-Type-Options: nosniff";
    more_set_headers "X-Frame-Options: DENY";
    more_set_headers "Referrer-Policy: origin-when-cross-origin";
    more_set_headers "Strict-Transport-Security: $hsts_header";
    more_set_headers "Alt-Svc: clear";
  '';
  # Answers the file /spiel/ has chosen and checked. A location of its own, because nginx drops try_files in a
  # location whose `if` matched.
  answer = directives: {
    root = cfg.root;
    extraConfig = ''
      internal;
      try_files /$game_target =404;
      default_type application/octet-stream;
      types {
        text/html html;
        text/javascript js mjs;
        text/css css;
        text/plain txt;
        application/json json;
        application/manifest+json webmanifest;
        application/wasm wasm;
        image/jpeg jpg;
        image/png png;
        image/svg+xml svg;
        image/webp webp;
        image/x-icon ico;
      }
      autoindex off;
      gzip off;
      gzip_static off;
      brotli off;
      ${directives}
      ${headers}
    '';
  };
in
{
  options.academy.backend.browserGame = {
    enable = lib.mkEnableOption "the browser build of the game below /spiel/ of the backend's own host";
    root = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/academy-game";
      description = ''
        Persistent root of the published builds: `releases/<id>/` holds one build each, `current` links to the
        served one, `previous/<id>` names the build served before it, and `by-sha1/<sha1>.<extension>` holds the
        files of all kept builds as hard links. It is neither built nor backed up here; the publisher uploads it
        and can do so again.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.academy.backend.enable;
        message = "The browser game is served by the virtual host of the Academy backend.";
      }
      {
        assertion = builtins.match "/[A-Za-z0-9/_-]+" cfg.root != null;
        message = "The game root must be an absolute path without shell or nginx metacharacters.";
      }
    ];

    systemd.tmpfiles.rules = [
      "d ${cfg.root} 0755 root root -"
      "d ${cfg.root}/releases 0755 root root -"
      "d ${cfg.root}/by-sha1 0755 root root -"
    ];
    environment.persistence."/persistent/cache".directories = [ cfg.root ];

    services.nginx.virtualHosts.${config.academy.backend.domain}.locations = {
      "= /spiel".return = "308 /spiel/$is_args$args";

      # Every path below it is answered here and never reaches the backend.
      "^~ /spiel/" = {
        root = cfg.root;
        extraConfig = ''
          # The publisher switches releases with the link `current`; no other link is followed, here in every -f.
          disable_symlinks on from=$document_root/current/;
          if ($uri ~ "/\.|\.br$") { return 404; }
          set $game_file index.html;
          if ($uri ~ "^/spiel/(.+)$") { set $game_file $1; }
          set $game_target current/$game_file;
          # sw.js names the SHA-1 it expects (?v=). While that release is kept, a tab opened before a switch still
          # gets its own bytes; otherwise it gets the current file and the worker notices the difference itself.
          set $game_kept "";
          if ($uri ~ "\.([a-z0-9]+)$") { set $game_kept $arg_v.$1; }
          if ($arg_v !~ "^[0-9a-f]{40}$") { set $game_kept ""; }
          if (-f $document_root/by-sha1/$game_kept) { set $game_target by-sha1/$game_kept; }
          if (!-f $document_root/$game_target) { return 404; }
          # The compressed copy answers whole files only: a range counts bytes of the file itself.
          set $game_answer raw;
          if (-f $document_root/$game_target.br) { set $game_answer packed; }
          if ($http_range) { set $game_answer raw; }
          rewrite ^ /_spiel-$game_answer last;
          ${headers}
        '';
      };
      "= /_spiel-raw" = answer "brotli_static off;";
      # brotli_static never finds the copy with disable_symlinks (ngx_brotli opens it as a directory then); file and
      # copy were checked above.
      "= /_spiel-packed" = answer "brotli_static on;";
    };
  };
}
