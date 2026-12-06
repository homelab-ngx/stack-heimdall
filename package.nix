{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  # Where the stack keeps Heimdall's state. The package links its writable
  # paths there.
  dataDir,
}:

# Heimdall from its release tag. The tag ships vendor/ and the built assets
# in public/, so the package is the source as it is, with no composer or npm
# step. nixpkgs has no package for it: its "heimdall" is a firmware flasher.
#
# Laravel writes to paths inside its own tree. Each is a link to dataDir:
#   .env               APP_KEY, made at the first start
#   storage/           sessions, caches, compiled views, uploaded icons and
#                      backgrounds (storage/app/public)
#   bootstrap/cache/   Laravel's package and service caches
#   app/SupportedApps/ the app definitions Heimdall downloads for its tiles
#   public/storage     storage/app/public, served by nginx
# The shipped storage/ is kept at share/heimdall-storage to seed the first
# start.
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "heimdall";
  version = "2.8.5";

  src = fetchFromGitHub {
    owner = "linuxserver";
    repo = "Heimdall";
    tag = "v${finalAttrs.version}";
    hash = "sha256-eMXMkBT/Xi2b49h3DIPrAGfAMyrIzxQK6FQiavXaiFY=";
  };

  dontBuild = true;

  installPhase = ''
    runHook preInstall

    # The SQLite path is always joined to database/, which is read-only in
    # the store. Take an absolute DB_DATABASE as it is.
    substituteInPlace config/database.php \
      --replace-fail "database_path(env('DB_DATABASE', 'app.sqlite'))" \
                     "env('DB_DATABASE', database_path('app.sqlite'))"

    mkdir -p $out/share
    cp -r storage $out/share/heimdall-storage
    rm -rf storage bootstrap/cache public/storage app/SupportedApps tests docker .env
    cp -r . $out/share/heimdall

    cd $out/share/heimdall
    ln -s ${dataDir}/.env .env
    ln -s ${dataDir}/storage storage
    ln -s ${dataDir}/cache bootstrap/cache
    ln -s ${dataDir}/SupportedApps app/SupportedApps
    ln -s ${dataDir}/storage/app/public public/storage

    runHook postInstall
  '';

  meta = {
    description = "Application dashboard and launcher";
    homepage = "https://heimdall.site";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
})
