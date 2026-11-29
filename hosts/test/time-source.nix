{ env, ... }:

{
  # Sandkasten has no public network: Test keeps its public upstreams and serves time only to Sandkasten.
  services.chrony = {
    enable = true;
    makestep.enable = false;
    extraConfig = ''
      bindaddress ${env.host.test}
      bindaddress ::1
      allow ${env.host.sandkasten}/32
      cmdport 0
    '';
  };

  environment.persistence."/persistent/data".directories = [
    {
      directory = "/var/lib/chrony";
      user = "chrony";
      group = "chrony";
      mode = "0750";
    }
  ];
}
