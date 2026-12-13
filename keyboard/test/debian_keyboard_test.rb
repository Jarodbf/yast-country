#!/usr/bin/env rspec
# Debian port: keyboard layout in /etc/default/keyboard (XKB names)

require_relative "test_helper"
require "tmpdir"
require "y2keyboard/debian_xkb"
require "y2keyboard/strategies/debian_strategy"
require "y2keyboard/strategies/kb_strategy"

Yast.import "Keyboard"

describe "Keyboard on Debian", debian: true do
  XKB_LIST_SAMPLE = <<~LST.freeze
    ! model
      pc105           Generic 105-key PC

    ! layout
      us              English (US)
      be              Belgian
      am              Armenian
      ch              German (Switzerland)
      fi              Finnish
      ru              Russian
      ara             Arabic
      de              German

    ! variant
      dvorak          us: English (Dvorak)
      fr              ch: French (Switzerland)
      nodeadkeys      de: German (no dead keys)
      oss             be: Belgian (alt.)

    ! option
      grp:alt_shift_toggle Alt+Shift
  LST

  KEYBOARD_CONFIG_SAMPLE = <<~'SH'.freeze
    layout_priority=critical
    case "$locale" in
        # Keyboards for countries
        *_BE*)
    	XKBLAYOUT=be  # Belgium
    	;;
        fr_CH*)
    	XKBLAYOUT=ch # Switzerland
    	XKBVARIANT=fr # French
    	;;
        *_RU*)
    	XKBLAYOUT=us,ru # Russia
    	layout_priority=critical
    	;;
        eo|eo.*|eo_*|eo\@*)
    	XKBLAYOUT=epo # Esperanto
    	;;
        fr_*)
    	XKBLAYOUT=fr # France
    	XKBVARIANT=latin9
    	;;
        *)
    	XKBLAYOUT=us
    	;;
    esac
    case "$other" in
        *) XKBLAYOUT=zz ;;
    esac
  SH

  let(:dir) { Dir.mktmpdir }
  let(:keyboard_file) { File.join(dir, "keyboard") }

  before do
    xkb_list = File.join(dir, "evdev.lst")
    File.write(xkb_list, XKB_LIST_SAMPLE)
    stub_const("Y2Keyboard::DebianXkb::XKB_LIST", xkb_list)
    stub_const("Y2Keyboard::DebianXkb::KEYBOARD_FILE", keyboard_file)
    keyboard_config = File.join(dir, "keyboard-configuration.config")
    File.write(keyboard_config, KEYBOARD_CONFIG_SAMPLE)
    stub_const("Y2Keyboard::DebianXkb::KEYBOARD_CONFIG", keyboard_config)
    Y2Keyboard::DebianXkb.reset
    Keyboards.instance_variable_set(:@debian_keyboards, nil)
  end

  after do
    FileUtils.rm_rf(dir)
    Y2Keyboard::DebianXkb.reset
    Keyboards.instance_variable_set(:@debian_keyboards, nil)
  end

  describe Y2Keyboard::DebianXkb do
    describe ".xkb_for" do
      it "splits layout-variant codes" do
        expect(described_class.xkb_for("ch-fr")).to eq(["ch", "fr"])
        expect(described_class.xkb_for("de-nodeadkeys")).to eq(["de", "nodeadkeys"])
        expect(described_class.xkb_for("us")).to eq(["us", ""])
      end

      it "knows the codes whose XKB name differs" do
        expect(described_class.xkb_for("arabic")).to eq(["ara", ""])
        expect(described_class.xkb_for("fi-kotoistus")).to eq(["fi", ""])
      end

      it "returns nil for layouts or variants XKB does not have" do
        expect(described_class.xkb_for("xx")).to be_nil
        expect(described_class.xkb_for("ch-bogus")).to be_nil
        expect(described_class.xkb_for("")).to be_nil
      end
    end

    describe ".extra_keyboards" do
      let(:known) do
        [{ "code" => "us", "alias" => "english-us" }, { "code" => "ch-fr", "alias" => "french-ch" },
         { "code" => "fi-kotoistus", "alias" => "finnish" }, { "code" => "xx", "alias" => "be" }]
      end

      it "adds the XKB layouts and variants YaST does not have, named by XKB" do
        extra = described_class.extra_keyboards(known)
        expect(extra).to include(
          { "description" => "Belgian (alt.)", "alias" => "be-oss", "code" => "be-oss" },
          { "description" => "English (Dvorak)", "alias" => "us-dvorak", "code" => "us-dvorak" }
        )
        expect(extra.map { |k| k["code"] }).to_not include("us", "ch-fr", "fi")
      end

      it "renames an alias YaST already uses" do
        belgian = described_class.extra_keyboards(known).find { |k| k["code"] == "be" }
        expect(belgian["alias"]).to eq("xkb-be")
      end
    end

    describe ".layout_for_locale" do
      it "reads the locale table of keyboard-configuration, first match wins" do
        expect(described_class.layout_for_locale("fr_BE")).to eq(["be", ""])
        expect(described_class.layout_for_locale("nl_BE")).to eq(["be", ""])
        expect(described_class.layout_for_locale("fr_CH")).to eq(["ch", "fr"])
        expect(described_class.layout_for_locale("fr_FR")).to eq(["fr", "latin9"])
        expect(described_class.layout_for_locale("ru_RU")).to eq(["us,ru", ""])
        expect(described_class.layout_for_locale("eo")).to eq(["epo", ""])
        expect(described_class.layout_for_locale("ja_JP")).to eq(["us", ""])
      end

      it "returns nil without keyboard-configuration" do
        stub_const("Y2Keyboard::DebianXkb::KEYBOARD_CONFIG", File.join(dir, "missing"))
        expect(described_class.layout_for_locale("fr_BE")).to be_nil
      end
    end

    describe ".code_for" do
      let(:codes) { ["us", "ch", "ch-fr", "ru", "us-dvorak"] }

      it "finds the code of a layout and variant" do
        expect(described_class.code_for("ch", "fr", codes)).to eq("ch-fr")
        expect(described_class.code_for("us", "dvorak", codes)).to eq("us-dvorak")
      end

      it "skips the us fallback of non-Latin layouts, before or after" do
        expect(described_class.code_for("ru,us", ",", codes)).to eq("ru")
        expect(described_class.code_for("us,ru", ",", codes)).to eq("ru")
      end

      it "falls back to the layout when the variant is unknown to YaST" do
        expect(described_class.code_for("ch", "de_nodeadkeys", codes)).to eq("ch")
      end

      it "returns nil without a layout" do
        expect(described_class.code_for("", "", codes)).to be_nil
      end
    end

    describe ".read_settings" do
      it "reads quoted and unquoted values, ignoring comments" do
        File.write(keyboard_file, "# KEYBOARD CONFIGURATION FILE\nXKBMODEL=\"pc105\"\n" \
          "XKBLAYOUT=ch\nXKBVARIANT=\"fr\"\nXKBOPTIONS=\"\"\nBACKSPACE=\"guess\"\n")
        expect(described_class.read_settings).to eq(
          "XKBMODEL" => "pc105", "XKBLAYOUT" => "ch", "XKBVARIANT" => "fr", "XKBOPTIONS" => ""
        )
      end

      it "returns an empty hash without the file" do
        expect(described_class.read_settings).to eq({})
      end
    end

    describe ".settings_for" do
      it "keeps the model and the options" do
        current = { "XKBMODEL" => "pc104", "XKBOPTIONS" => "ctrl:nocaps" }
        expect(described_class.settings_for("ch-fr", current)).to eq(
          layout: "ch", model: "pc104", variant: "fr", options: "ctrl:nocaps"
        )
      end

      it "adds a us layout and Alt+Shift to non-Latin layouts" do
        expect(described_class.settings_for("ru", {})).to eq(
          layout: "us,ru", model: "pc105", variant: ",", options: "grp:alt_shift_toggle"
        )
      end

      it "removes the switch option for a Latin layout" do
        current = { "XKBOPTIONS" => "grp:alt_shift_toggle,ctrl:nocaps" }
        expect(described_class.settings_for("us", current)[:options]).to eq("ctrl:nocaps")
      end

      it "adds a us layout to every non-Latin layout of keyboard-configuration" do
        expect(described_class.settings_for("am", {})[:layout]).to eq("us,am")
      end

      it "returns nil for a code unknown to XKB" do
        expect(described_class.settings_for("xx", {})).to be_nil
      end
    end
  end

  describe Y2Keyboard::Strategies::DebianStrategy do
    before do
      allow(Yast::Execute).to receive(:on_target!)
      allow(Dir).to receive(:[]).and_call_original
      allow(Dir).to receive(:[]).with("/tmp/.X11-unix/X*").and_return([])
    end

    describe "#codes" do
      it "lists the YaST codes XKB knows and every other XKB layout and variant" do
        expect(subject.codes).to include("us", "ch-fr", "ru", "arabic", "be", "be-oss", "am")
        expect(subject.codes).to_not include("gb", "jp")
      end
    end

    describe "#apply_layout" do
      it "writes the layout with localectl, without /etc/vconsole.conf" do
        expect(Yast::Execute).to receive(:on_target!).with(
          "localectl", "--no-convert", "set-x11-keymap", "ch", "pc105", "fr", ""
        )
        subject.apply_layout("ch-fr")
      end

      it "reloads the console keyboard with console-setup" do
        expect(Yast::Execute).to receive(:on_target!).with("systemctl", "restart", "keyboard-setup.service")
        subject.apply_layout("ch-fr")
      end

      it "sends the layout to the running X servers through udev" do
        expect(Yast::Execute).to receive(:on_target!)
          .with("udevadm", "trigger", "--subsystem-match=input", "--action=change")
        subject.apply_layout("ch-fr")
      end

      context "with a running X display" do
        let(:env) { { "DISPLAY" => ":0", "XAUTHORITY" => "/run/sddm/auth" } }
        let(:set_be) do
          ["/usr/bin/setxkbmap", "-option", "", "-model", "pc105", "-layout", "be",
           "-variant", "", "-option", "", env: env]
        end
        let(:query) { ["/usr/bin/setxkbmap", "-query", stdout: :capture, env: env] }

        before do
          allow(File).to receive(:executable?).and_call_original
          allow(File).to receive(:executable?).with("/usr/bin/setxkbmap").and_return(true)
          allow(Dir).to receive(:[]).with("/tmp/.X11-unix/X*").and_return(["/tmp/.X11-unix/X0"])
          allow(subject).to receive(:x_authorities).and_return(["/run/sddm/auth"])
          allow(subject).to receive(:sleep)
        end

        it "waits for udev, then sets the whole layout with setxkbmap" do
          allow(Yast::Execute).to receive(:on_target!).with(*query)
            .and_return("rules:      evdev\nmodel:      pc105\nlayout:     be\n")
          expect(Yast::Execute).to receive(:on_target!).with("udevadm", "settle", "--timeout=5").ordered
          expect(Yast::Execute).to receive(:on_target!).with(*set_be).once.ordered
          subject.apply_layout("be")
        end

        it "sets it again when Xorg put back the old variant and options" do
          stale = "model:      pc105\nlayout:     be\nvariant:    ,\noptions:    grp:alt_shift_toggle\n"
          allow(Yast::Execute).to receive(:on_target!).with(*query)
            .and_return(stale, "model:      pc105\nlayout:     be\n")
          expect(Yast::Execute).to receive(:on_target!).with(*set_be).twice
          subject.apply_layout("be")
        end

        it "gives up after a few tries" do
          allow(Yast::Execute).to receive(:on_target!).with(*query).and_return("layout:     fr\n")
          expect(Yast::Execute).to receive(:on_target!).with(*set_be).exactly(4).times
          subject.apply_layout("be")
        end
      end

      it "does nothing without a layout or with a code unknown to XKB" do
        expect(Yast::Execute).to_not receive(:on_target!)
        subject.apply_layout("")
        subject.apply_layout("xx")
      end

      it "does not fail when the console cannot be reloaded" do
        allow(Yast::Execute).to receive(:on_target!).with("systemctl", any_args)
          .and_raise(Cheetah::ExecutionFailed.new([], 1, "", "error"))
        expect(Yast::Execute).to receive(:on_target!).with("udevadm", any_args)
        expect { subject.apply_layout("us") }.to_not raise_error
      end
    end

    describe "#current_layout" do
      it "returns the YaST code of /etc/default/keyboard" do
        File.write(keyboard_file, "XKBLAYOUT=\"us,ru\"\nXKBVARIANT=\",\"\n")
        expect(subject.current_layout).to eq("ru")
      end

      it "returns the code of an XKB variant YaST does not have" do
        File.write(keyboard_file, "XKBLAYOUT=\"be\"\nXKBVARIANT=\"oss\"\n")
        expect(subject.current_layout).to eq("be-oss")
      end

      it "returns an empty string for a layout XKB does not know" do
        File.write(keyboard_file, "XKBLAYOUT=\"zz\"\n")
        expect(subject.current_layout).to eq("")
      end
    end
  end

  describe Y2Keyboard::Strategies::KbStrategy do
    it "previews the layout on the console with ckbcomp and loadkeys" do
      allow(Dir).to receive(:[]).and_call_original
      allow(Dir).to receive(:[]).with("/dev/tty[0-9]*").and_return(["/dev/tty1"])
      expect(Yast::Execute).to receive(:on_target!).with(
        ["ckbcomp", "-model", "pc105", "-layout", "ch", "-variant", "fr", "-option", ""],
        ["loadkeys", "-C", "/dev/tty1", "-"]
      )
      subject.set_layout("ch-fr")
    end
  end

  describe Yast::Keyboard do
    it "suggests the keyboard Debian gives to a language (fr_BE: Belgian)" do
      expect(subject.GetKeyboardForLanguage("fr_BE", "english-us")).to eq("belgian")
      expect(subject.GetKeyboardForLanguage("fr_CH", "english-us")).to eq("french-ch")
      expect(subject.GetKeyboardForLanguage("ru_RU", "english-us")).to eq("russian")
    end

    it "reads the current layout from /etc/default/keyboard" do
      File.write(keyboard_file, "XKBLAYOUT=\"ch\"\nXKBVARIANT=\"fr\"\n")
      subject.Read
      expect(subject.current_kbd).to eq("french-ch")
    end
  end
end
