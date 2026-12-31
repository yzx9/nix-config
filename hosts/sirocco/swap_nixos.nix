{
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50; # 32GB zram logical capacity
    priority = 100; # Prefer zram over disk swap
  };

  boot.kernel.sysctl."vm.swappiness" = 100;
}
