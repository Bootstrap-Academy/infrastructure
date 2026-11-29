{ env, ... }:

{
  # No public network here: take time from Test over the private network only.
  services.timesyncd = {
    enable = true;
    servers = [ env.host.test ];
    fallbackServers = [ ];
  };
}
