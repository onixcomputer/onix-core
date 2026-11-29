# Disk layout for a molten cohort guest, as machines/chv-dev1/disko.nix:
# one ext4 partition on virtio-blk /dev/vda, no ESP, no bootloader. GPT is
# required: cloud-hypervisor disables writes to sector 0 of raw images, so the
# filesystem starts at an offset (partition 1). bootstrap.sh creates the same
# layout on the host image. ext4 keeps its default write barriers, and Cloud
# Hypervisor fsyncs the image on every guest flush.
{
  disko.devices.disk.main = {
    device = "/dev/vda";
    type = "disk";
    content = {
      type = "gpt";
      partitions = {
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
          };
        };
      };
    };
  };
}
