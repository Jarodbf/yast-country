#!/usr/bin/env rspec

# Debian port: time zone and hardware clock set with timedatectl

require_relative "test_helper"
require "tmpdir"
require "fileutils"

describe "Yast::Timezone on Debian", debian: true do
  subject { Yast::Timezone }

  let(:bash_output) { path(".target.bash_output") }

  before do
    allow(Yast::SCR).to receive(:Execute).and_return("exit" => 0, "stdout" => "", "stderr" => "")
    allow(Yast::SCR).to receive(:Write)
    allow(Yast::WFM).to receive(:Execute)
    Yast.import "Timezone"
    allow(Yast::Stage).to receive(:initial).and_return(false)
    allow(Yast::Mode).to receive(:mode).and_return("normal")
    allow(Yast::Mode).to receive(:config).and_return(false)
    Yast::Timezone.main
  end

  before do
    allow(File).to receive(:exist?).and_call_original
    allow(File).to receive(:exist?).with("/etc/timezone").and_return(false)
  end

  describe "/etc/timezone" do
    before do
      allow(File).to receive(:exist?).with("/etc/timezone").and_return(true)
      allow(Yast::SCR).to receive(:Execute).with(bash_output, /timedatectl set-timezone/)
        .and_return("exit" => 0, "stdout" => "", "stderr" => "")
    end

    it "is updated with the zone when the time zone is set (as tzdata does)" do
      expect(File).to receive(:write).with("/etc/timezone", "Europe/Paris\n")
      subject.Set("Europe/Paris", true)
    end

    it "is updated when the time zone is saved" do
      subject.timezone = "Europe/Paris"
      allow(subject).to receive(:ReadAdjTime).and_return(["0.0 0 0.0", "0", "UTC"])
      expect(File).to receive(:write).with("/etc/timezone", "Europe/Paris\n")
      subject.Save
    end

    it "is not created when missing" do
      allow(File).to receive(:exist?).with("/etc/timezone").and_return(false)
      expect(File).to_not receive(:write)
      subject.Set("Europe/Paris", true)
    end

    it "is not written when timedatectl fails" do
      allow(Yast::SCR).to receive(:Execute).with(bash_output, /timedatectl set-timezone/)
        .and_return("exit" => 1, "stdout" => "", "stderr" => "error")
      expect(File).to_not receive(:write)
      subject.Set("Europe/Paris", true)
    end
  end

  describe "#Set" do
    it "applies the time zone with timedatectl" do
      expect(Yast::SCR).to receive(:Execute)
        .with(bash_output, "/usr/bin/timedatectl set-timezone Europe/Brussels")
      subject.Set("Europe/Brussels", true)
      expect(subject.timezone).to eq("Europe/Brussels")
    end

    it "neither runs zic nor sets the system clock from the hardware clock" do
      expect(Yast::SCR).to_not receive(:Execute).with(anything, /zic|hwclock|systemctl/)
      subject.Set("Europe/Brussels", true)
    end

    it "changes nothing on the system when not asked to" do
      expect(Yast::SCR).to_not receive(:Execute)
      subject.Set("Europe/Brussels", false)
    end

    it "still returns the region of the time zone" do
      expect(subject.Set("Europe/Brussels", true)).to be_a(Integer)
    end
  end

  describe "#Save" do
    before do
      subject.timezone = "Europe/Brussels"
      allow(subject).to receive(:ReadAdjTime).and_return(["0.0 0 0.0", "0", "UTC"])
    end

    it "writes the time zone with timedatectl" do
      expect(Yast::SCR).to receive(:Execute)
        .with(bash_output, "/usr/bin/timedatectl set-timezone Europe/Brussels")
      subject.Save
    end

    it "does not write /etc/sysconfig/clock nor /etc/adjtime directly" do
      expect(Yast::SCR).to_not receive(:Write)
      subject.Save
    end

    it "leaves the hardware clock alone when it does not change" do
      subject.hwclock = "-u"
      expect(Yast::SCR).to_not receive(:Execute).with(bash_output, /set-local-rtc/)
      subject.Save
    end

    it "switches the hardware clock to local time with timedatectl" do
      subject.hwclock = "--localtime"
      expect(Yast::SCR).to receive(:Execute).with(bash_output, "/usr/bin/timedatectl set-local-rtc 1")
      subject.Save
    end

    it "switches the hardware clock back to UTC" do
      allow(subject).to receive(:ReadAdjTime).and_return(["0.0 0 0.0", "0", "LOCAL"])
      subject.hwclock = "-u"
      expect(Yast::SCR).to receive(:Execute).with(bash_output, "/usr/bin/timedatectl set-local-rtc 0")
      subject.Save
    end

    it "does not run dracut (not Debian's initramfs tool)" do
      subject.call_mkinitrd = true
      expect(Yast::SCR).to_not receive(:Execute).with(anything, /dracut/)
      subject.Save
    end
  end

  describe "#Read" do
    it "reads the time zone of the /etc/localtime link" do
      allow(Yast::FileUtils).to receive(:IsLink).with("/etc/localtime").and_return(true)
      allow(Yast::SCR).to receive(:Read).and_call_original
      allow(Yast::SCR).to receive(:Read).with(path(".target.symlink"), "/etc/localtime")
        .and_return("/usr/share/zoneinfo/Europe/Brussels")
      allow(subject).to receive(:ReadAdjTime).and_return(["0.0 0 0.0", "0", "LOCAL"])
      subject.Read
      expect(subject.timezone).to eq("Europe/Brussels")
      expect(subject.hwclock).to eq("--localtime")
    end

    it "reads the relative link written by timedatectl" do
      allow(Yast::FileUtils).to receive(:IsLink).with("/etc/localtime").and_return(true)
      allow(Yast::SCR).to receive(:Read).and_call_original
      allow(Yast::SCR).to receive(:Read).with(path(".target.symlink"), "/etc/localtime")
        .and_return("../usr/share/zoneinfo/America/New_York")
      allow(subject).to receive(:ReadAdjTime).and_return(nil)
      subject.Read
      expect(subject.timezone).to eq("America/New_York")
    end
  end

  describe "#SetTime" do
    before do
      allow(Yast::Arch).to receive(:s390).and_return(false)
      subject.hwclock = "-u"
      subject.timezone = "Europe/Brussels"
    end

    it "gives hwclock an ISO date (util-linux 2.38 refuses MM/DD/YYYY)" do
      expect(Yast::SCR).to receive(:Execute)
        .with(path(".target.bash"), /hwclock --set -u --date="2026-12-06 08:05:09"/).and_return(0)
      expect(Yast::SCR).to receive(:Execute).with(path(".target.bash"), /hwclock --hctosys/)
      subject.SetTime("2026", "12", "6", "8", "5", "9")
    end

    it "sets only the system time, with the same date, without hardware clock" do
      allow(Yast::SCR).to receive(:Execute).with(path(".target.bash"), /hwclock --set/).and_return(1)
      expect(Yast::SCR).to receive(:Execute)
        .with(path(".target.bash"), /date --set="2026-12-06 08:05:09"/)
      subject.SetTime("2026", "12", "6", "8", "5", "9")
    end
  end

  describe "#GetTimezoneForLanguage" do
    let(:zoneinfo) { Dir.mktmpdir }

    before do
      FileUtils.mkdir_p(File.join(zoneinfo, "America"))
      FileUtils.mkdir_p(File.join(zoneinfo, "US"))
      File.write(File.join(zoneinfo, "America", "New_York"), "TZif")
      File.symlink("../America/New_York", File.join(zoneinfo, "US", "Eastern"))
      stub_const("Yast::TimezoneClass::ZONEINFO_DIR", zoneinfo)
      allow(subject).to receive(:get_lang2tz)
        .and_return("en_US" => "US/Eastern", "fr_BE" => "Europe/Brussels", "xx_XX" => "Mars/Base")
    end

    after { FileUtils.rm_rf(zoneinfo) }

    it "gives the real zone of an old tzdata name (US/Eastern is a link)" do
      expect(subject.GetTimezoneForLanguage("en_US", "UTC")).to eq("America/New_York")
      expect(subject.GetTimezoneCountry(subject.GetTimezoneForLanguage("en_US", "UTC")))
        .to start_with("USA / ")
    end

    it "keeps a zone YaST knows, or one it cannot resolve" do
      expect(subject.GetTimezoneForLanguage("fr_BE", "UTC")).to eq("Europe/Brussels")
      expect(subject.GetTimezoneForLanguage("xx_XX", "UTC")).to eq("Mars/Base")
    end
  end

  describe "#ReadAdjTime" do
    it "reads /etc/adjtime again each time (timedatectl changes it)" do
      expect(Yast::SCR).to receive(:Read).with(path(".target.string"), "/etc/adjtime")
        .and_return("0.0 0 0.0\n0\nUTC\n", "0.0 0 0.0\n0\nLOCAL\n")
      expect(subject.ReadAdjTime.last).to eq("UTC")
      expect(subject.ReadAdjTime.last).to eq("LOCAL")
    end
  end
end
