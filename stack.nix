{ config, lib, pkgs, ... }:

# Heimdall, served by nginx and a php-fpm pool, with its SQLite database.
#
# Its state is in /var/lib/heimdall:
#   database/app.sqlite  the tiles, tags, users and settings
#   .env                 APP_KEY, made at the first start
#   storage/app/public   uploaded icons and backgrounds
#   SupportedApps/       the app definitions it downloads for its tiles
#   storage/framework, storage/logs and cache/ are made again.

let
  dataDir = "/var/lib/heimdall";
  dumpDir = "/var/backup/heimdall";
  port = 8080;

  heimdall = pkgs.callPackage ./package.nix { inherit dataDir; };
  app = "${heimdall}/share/heimdall";

  php = pkgs.php84.buildEnv {
    extensions = { enabled, all }: enabled ++ (with all; [ intl zip pdo_sqlite sqlite3 ]);
    extraConfig = ''
      memory_limit = 256M
      upload_max_filesize = 20M
      post_max_size = 20M
    '';
  };

  envFile = "/run/heimdall/env";

  # Heimdall's settings, written at each start as root, since /run/secrets is
  # root's. php-fpm and the setup step read them from the environment;
  # Laravel's .env only adds what is not set there (APP_KEY).
  #
  # - APP_URL and TRUSTED_HOSTS: its route, and the stack's own address for
  #   the health probe, which sends the address as Host.
  # - ALLOW_INTERNAL_REQUESTS: a tile's stats are fetched by the server, and
  #   a linked stack answers on a private address. The stack's firewall
  #   already limits what it can reach.
  startEnv = pkgs.writeShellScript "heimdall-env" ''
    set -eu
    value() { if [ -s "/run/secrets/$1" ]; then cat "/run/secrets/$1"; fi; }
    domain=$(value HOMELAB_DOMAIN)
    gateway=$(value HOMELAB_GATEWAY)
    install -d -m 0755 /run/heimdall
    umask 077
    cat > ${envFile}.new <<EOF
    APP_NAME=Heimdall
    APP_ENV=production
    APP_DEBUG=false
    APP_URL=https://heimdall.$domain
    FORCE_HTTPS=true
    TRUSTED_HOSTS=heimdall.$domain,''${gateway%.*}.2
    DB_CONNECTION=sqlite
    DB_DATABASE=${dataDir}/database/app.sqlite
    LOG_CHANNEL=stderr
    CACHE_STORE=file
    SESSION_DRIVER=file
    QUEUE_CONNECTION=sync
    ALLOW_INTERNAL_REQUESTS=true
    EOF
    mv ${envFile}.new ${envFile}
  '';

  # The folders Heimdall writes to, its APP_KEY, and its database: Heimdall
  # makes and migrates the database when it boots, so one artisan command
  # as its user does that before php-fpm takes requests.
  setup = pkgs.writeShellScript "heimdall-setup" ''
    set -eu
    ${startEnv}
    install -d -m 0750 -o heimdall -g heimdall \
      ${dataDir} ${dataDir}/database ${dataDir}/cache ${dataDir}/SupportedApps ${dataDir}/storage
    # The shipped storage tree, for files and folders still missing.
    cp -rn --no-preserve=mode ${heimdall}/share/heimdall-storage/. ${dataDir}/storage/
    install -d ${dataDir}/storage/framework/cache/data ${dataDir}/storage/framework/sessions \
      ${dataDir}/storage/framework/views ${dataDir}/storage/logs ${dataDir}/storage/app/public/icons
    chown -R heimdall:heimdall ${dataDir}/storage
    chmod -R u+rwX,g+rX,g-w,o-rwx ${dataDir}/storage
    if [ ! -s ${dataDir}/.env ]; then
      (umask 077; echo "APP_KEY=base64:$(head -c 32 /dev/urandom | base64 -w0)" > ${dataDir}/.env)
      chown heimdall:heimdall ${dataDir}/.env
    fi
    set -a
    . ${envFile}
    set +a
    ${pkgs.util-linux}/bin/runuser -u heimdall -- ${php}/bin/php ${app}/artisan migrate --force --no-interaction
  '';

  # A copy of the database, made with SQLite's backup API, so a backup never
  # holds it caught halfway through a write.
  dumpDb = pkgs.writeShellScript "heimdall-dump" ''
    set -eu
    install -d -m 0700 ${dumpDir}
    db=${dataDir}/database/app.sqlite
    if [ ! -f "$db" ]; then
      echo "no database yet"
      exit 0
    fi
    rm -f ${dumpDir}/app.sqlite.new
    ${pkgs.sqlite}/bin/sqlite3 "$db" ".backup '${dumpDir}/app.sqlite.new'"
    mv ${dumpDir}/app.sqlite.new ${dumpDir}/app.sqlite
  '';
in
{
  users.users.heimdall = {
    isSystemUser = true;
    group = "heimdall";
    home = dataDir;
  };
  users.groups.heimdall = { };
  # nginx serves the uploaded icons from storage/app/public.
  users.users.nginx.extraGroups = [ "heimdall" ];

  environment.systemPackages = [ pkgs.sqlite ];

  systemd.services.heimdall-setup = {
    description = "Prepare Heimdall's state and database";
    wantedBy = [ "multi-user.target" ];
    before = [ "phpfpm-heimdall.service" ];
    requiredBy = [ "phpfpm-heimdall.service" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = setup;
    };
  };

  services.phpfpm.pools.heimdall = {
    user = "heimdall";
    group = "heimdall";
    phpPackage = php;
    settings = {
      "listen.owner" = config.services.nginx.user;
      "listen.group" = config.services.nginx.group;
      "pm" = "dynamic";
      "pm.max_children" = 8;
      "pm.start_servers" = 2;
      "pm.min_spare_servers" = 1;
      "pm.max_spare_servers" = 3;
      # The settings come from the service's environment file.
      "clear_env" = "no";
      # Laravel logs to stderr; this sends it to the journal.
      "catch_workers_output" = "yes";
      "decorate_workers_output" = "no";
    };
  };

  systemd.services.phpfpm-heimdall = {
    after = [ "heimdall-setup.service" ];
    serviceConfig.EnvironmentFile = envFile;
  };

  services.nginx = {
    enable = true;
    virtualHosts.heimdall = {
      default = true;
      listen = [ { addr = "0.0.0.0"; inherit port; } ];
      root = "${app}/public";
      extraConfig = ''
        index index.php;
        client_max_body_size 20M;
      '';
      locations."/".tryFiles = "$uri $uri/ /index.php?$query_string";
      locations."~ \\.php$".extraConfig = ''
        fastcgi_split_path_info ^(.+\.php)(/.+)$;
        fastcgi_pass unix:${config.services.phpfpm.pools.heimdall.socket};
        include ${config.services.nginx.package}/conf/fastcgi_params;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        fastcgi_param PATH_INFO $fastcgi_path_info;
      '';
    };
  };

  systemd.services.heimdall-dump = {
    description = "Copy Heimdall's database for a backup";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = dumpDb;
    };
  };
}
