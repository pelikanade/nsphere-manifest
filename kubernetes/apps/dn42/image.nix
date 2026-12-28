{ pkgs }:
pkgs.dockerTools.buildLayeredImage {
  name = "localhost/dn42-router";
  contents = [
    pkgs.dockerTools.binSh
    (pkgs.buildEnv {
      name = "dn42-tools";
      paths = with pkgs; [
        bird2
        coreutils
        gawk
        getent
        iproute2
        iputils
        nftables
        wireguard-tools
      ];
      pathsToLink = [ "/bin" ];
    })
  ];
  config.Env = [ "PATH=/bin" ];
}
