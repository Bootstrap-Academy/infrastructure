{ lib, pkgs, ... }:

{
  tree-root-file = "flake.nix";
  on-unmatched = "error";

  excludes = [
    "**/__pycache__/**"
    ".envrc"
    "LICENSE"
    "*.md"
    "*.patch"
    ".gitignore"
    "flake.lock"
    "hosts/*/hardware-configuration.nix"
    "hosts/*/secrets.yml"
    "scripts/grafana-key-migration.py"
    "tests/grafana-key-fixture.py"
    "tests/sandbox-hardening.py"
    "hosts/prod/grafana-runtime-key.yml"
    "scripts/release-preflight.py"
    "scripts/alertmanager-config.py"
    "scripts/backup-metrics.py"
    "scripts/test-alerting.py"
    "scripts/test-backup-preparation.py"
    "scripts/test-postgres-startup-crash.py"
    "scripts/test-private-lesson-headers.py"
    "scripts/test-lesson-package-headers.py"
    "scripts/test-browser-game.py"
    "scripts/profile-publication-guard.py"
    "tests/profile-publication-fixture.py"
  ];

  formatter.nixfmt = {
    command = lib.getExe pkgs.nixfmt;
    includes = [ "*.nix" ];
    options = [ "--strict" ];
  };

  formatter.prettier = {
    command = lib.getExe pkgs.prettier;
    includes = [
      "*.js"
      "*.mjs"
      "*.json"
      "*.yaml"
      "*.yml"
    ];
    options = [ "--write" ];
  };
}
