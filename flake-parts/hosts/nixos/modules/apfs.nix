{
  pkgs,
  config,
  ...
}: {
  system.fsPackages = [pkgs.apfsprogs];
  boot = {
    # apfs 0.3.22 does not compile against Linux 7.4; drop this pin once it does.
    kernelPackages = pkgs.linuxPackages_7_3;
    extraModulePackages = [config.boot.kernelPackages.apfs];
    initrd.kernelModules = ["apfs"];
  };
}
