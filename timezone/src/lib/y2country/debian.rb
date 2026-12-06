module Y2Country
  # Debian port: the time zone and the hardware clock are set with
  # timedatectl (systemd-timedated), Debian has no /etc/sysconfig/clock
  #
  # @return [Boolean] whether the system is Debian
  def self.debian?
    ::File.exist?("/etc/debian_version")
  end
end
