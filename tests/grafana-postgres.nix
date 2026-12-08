{ self, testers, ... }:
let
  name = "prod-postgres-academy";
  uid = "af2lqa12rucxsc";
  passwordFile = "/run/grafana-test/postgres_password";
in
testers.runNixOSTest {
  name = "grafana-postgres";
  nodes.machine = { pkgs, lib, ... }: {
    imports = [
      ../modules/backup.nix
      # Only the option modules/postgres.nix reads; the disko layout itself is not needed here.
      { options.filesystems.defaultLayout = lib.mkEnableOption "the default filesystem layout"; }
      ../modules/grafana-postgres.nix
      ../modules/postgres.nix
      self.inputs.impermanence.nixosModule
    ];
    virtualisation.memorySize = 2048;
    environment.systemPackages = [
      pkgs.curl
      pkgs.sqlite
    ];
    environment.etc."grafana-test-admin".text = "test-admin-password";
    # The way back sets the role password from the file on fd 3, like the release's host script.
    environment.etc."grafana-test-set-password.sql".text = ''
      \set raw `cat <&3`
      SELECT trim(both from replace(:'raw', E'\n', ''')) AS password \gset
      ALTER ROLE "grafana" WITH PASSWORD :'password';
    '';

    # Stands in for sops-nix: the role password file exists before PostgreSQL starts.
    systemd.services.grafana-test-secret = {
      wantedBy = [ "multi-user.target" ];
      before = [ "postgresql.service" ];
      requiredBy = [ "postgresql.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        install -d -m 0755 /run/grafana-test
        if [ ! -e ${passwordFile} ]; then
          printf %s old-password > ${passwordFile}
        fi
        chown grafana:grafana ${passwordFile}
        chmod 0400 ${passwordFile}
      '';
    };

    services.postgresql = {
      enable = true;
      ensureDatabases = [ "academy" ];
      ensureUsers = [ { name = "grafana"; } ];
      userPasswords.grafana = passwordFile;
    };

    services.grafana = {
      enable = true;
      settings = {
        server.http_addr = "127.0.0.1";
        analytics = {
          reporting_enabled = false;
          check_for_updates = false;
        };
        security = {
          admin_user = "admin";
          admin_password = "$__file{/etc/grafana-test-admin}";
          secret_key = "SW2YcwTIb9zpOOhoPsMm";
        };
      };
    };

    # The release: same datasource name and UID, password from the runtime file.
    specialisation.provisioned.configuration.monitoring.grafanaPostgres = {
      enable = true;
      inherit name uid passwordFile;
      database = "academy";
      jsonData = {
        postgresVersion = 1500;
        maxOpenConns = 100;
        maxIdleConns = 100;
        maxIdleConnsAuto = true;
        connMaxLifetime = 14400;
      };
    };
  };

  testScript =
    { nodes, ... }:
    let
      base = nodes.machine.system.build.toplevel;
      provisioned = "${base}/specialisation/provisioned";
    in
    ''
      import json

      api = "curl -fsS -u admin:test-admin-password -H 'Content-Type: application/json' http://127.0.0.1:3000"

      def get(path):
          return json.loads(machine.succeed(f"{api}{path}"))

      def post(path, body):
          machine.succeed(f"cat > /tmp/body.json <<'EOF'\n{json.dumps(body)}\nEOF")
          return json.loads(machine.succeed(f"{api}{path} -X POST --data @/tmp/body.json"))

      def healthy():
          h = get("/api/datasources/uid/${uid}/health")
          assert h["status"] == "OK", h
          r = post("/api/ds/query", {"queries": [{"refId": "A", "datasource": {"uid": "${uid}"},
              "rawSql": "select 1 as one", "format": "table"}], "from": "now-5m", "to": "now"})
          assert r["results"]["A"].get("status", 200) == 200 and "error" not in r["results"]["A"], r

      def login(password, ok):
          cmd = f"PGPASSWORD={password} psql -X -h 127.0.0.1 -U grafana -d academy -tAc 'select 1'"
          if ok:
              assert machine.succeed(cmd).strip() == "1"
          else:
              machine.fail(cmd)

      def write_password(value):
          machine.succeed(f"chmod 0600 ${passwordFile} && printf %s {value} > ${passwordFile} && chmod 0400 ${passwordFile}")

      machine.wait_for_unit("postgresql-setup.service")
      machine.wait_for_unit("grafana.service")
      machine.wait_for_open_port(3000)
      machine.wait_until_succeeds(f"{api}/api/health")

      with subtest("today: datasource created by hand in grafana.db"):
          login("old-password", True)
          created = post("/api/datasources", {"name": "${name}", "uid": "${uid}",
              "type": "grafana-postgresql-datasource", "access": "proxy", "url": "localhost:5432",
              "user": "grafana", "isDefault": True,
              "jsonData": {"database": "academy", "sslmode": "disable", "postgresVersion": 1500},
              "secureJsonData": {"password": "old-password"}})
          before = get("/api/datasources/uid/${uid}")
          assert before["readOnly"] is False, before
          post("/api/dashboards/db", {"overwrite": False, "dashboard": {"title": "Bootstrap Academy",
              "uid": "academy", "panels": [{"id": 1, "type": "table", "title": "one",
              "datasource": {"type": "grafana-postgresql-datasource", "uid": "${uid}"},
              "targets": [{"refId": "A", "rawSql": "select 1", "format": "table",
              "datasource": {"type": "grafana-postgresql-datasource", "uid": "${uid}"}}]}]}})
          healthy()

      def release():
          write_password("new-password")
          machine.succeed("${provisioned}/bin/switch-to-configuration test")

      with subtest("release: new value written, switch to the provisioned datasource"):
          pg_pid = machine.succeed("systemctl show -p MainPID --value postgresql").strip()
          machine.succeed("install -d -m 0700 /root/backup && sqlite3 'file:/var/lib/grafana/data/grafana.db?mode=ro' \".backup /root/backup/grafana.db\"")
          release()
          machine.wait_for_unit("grafana-postgres-password.service")
          machine.wait_for_unit("grafana.service")
          machine.wait_until_succeeds(f"{api}/api/health")
          assert machine.succeed("systemctl show -p MainPID --value postgresql").strip() == pg_pid
          login("old-password", False)
          login("new-password", True)
          after = get("/api/datasources/uid/${uid}")
          assert after["id"] == before["id"] and after["name"] == "${name}", after
          assert after["readOnly"] is True and after["isDefault"] is True, after
          assert after["jsonData"]["database"] == "academy", after
          assert len(get("/api/datasources")) == 1
          assert get("/api/dashboards/uid/academy")["dashboard"]["panels"][0]["datasource"]["uid"] == "${uid}"
          healthy()

      with subtest("way back: old system, grafana.db from the backup, role password from the file"):
          machine.succeed("${base}/bin/switch-to-configuration test")
          write_password("old-password")
          machine.succeed("systemctl stop grafana.service")
          machine.succeed("install -m 0640 -o grafana -g grafana /root/backup/grafana.db /var/lib/grafana/data/grafana.db")
          machine.succeed("runuser -u postgres -- psql -X -q -d postgres -v ON_ERROR_STOP=1 -f /etc/grafana-test-set-password.sql 3< ${passwordFile}")
          machine.succeed("systemctl start grafana.service")
          machine.wait_until_succeeds(f"{api}/api/health")
          assert machine.succeed("systemctl show -p MainPID --value postgresql").strip() == pg_pid
          login("old-password", True)
          login("new-password", False)
          back = get("/api/datasources/uid/${uid}")
          assert back["id"] == before["id"] and back["readOnly"] is False, back
          healthy()

      with subtest("release again after the way back"):
          release()
          machine.wait_for_unit("grafana-postgres-password.service")
          machine.wait_until_succeeds(f"{api}/api/health")
          login("old-password", False)
          login("new-password", True)
          assert get("/api/datasources/uid/${uid}")["readOnly"] is True
          healthy()

      with subtest("rotation: sops-nix restartUnits pick up the next value"):
          write_password("newer-password")
          machine.succeed("systemctl restart grafana-postgres-password.service grafana.service")
          machine.wait_until_succeeds(f"{api}/api/health")
          login("new-password", False)
          login("newer-password", True)
          healthy()

      with subtest("restart of postgresql-setup (restarts PostgreSQL as well) is followed by the password unit"):
          machine.succeed("systemctl restart postgresql-setup.service")
          machine.wait_for_unit("grafana-postgres-password.service")
          login("old-password", False)
          login("newer-password", True)
          healthy()

      with subtest("PostgreSQL restart reloads the credential"):
          machine.succeed("systemctl restart postgresql.service")
          machine.wait_for_unit("postgresql-setup.service")
          machine.wait_for_unit("grafana-postgres-password.service")
          login("newer-password", True)
          healthy()

      with subtest("no password in the Nix store or the journal"):
          ini = machine.succeed("tr '\\0' ' ' < /proc/$(systemctl show -p MainPID --value grafana)/cmdline | grep -o '/nix/store/[^ ]*-config.ini'").strip()
          prov = machine.succeed(f"sed -n 's/^provisioning=//p' {ini}").strip()
          machine.succeed(f"grep -R -F -q '$__file{{${passwordFile}}}' {prov}/datasources")
          machine.fail(f"grep -R -q -e new-password -e newer-password {ini} {prov}")
          units = "-u postgresql -u postgresql-setup -u grafana-postgres-password -u grafana"
          machine.succeed(f"journalctl -b {units} | grep -q 'Started\\|Finished'")
          machine.fail(f"journalctl -b {units} | grep -q -e new-password -e newer-password")
    '';
}
