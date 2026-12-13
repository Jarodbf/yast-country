#!/usr/bin/env rspec
# Debian port: languages are generated locales (/etc/locale.gen, locale-gen),
# the main language is in /etc/default/locale

require_relative "test_helper"
require "tmpdir"
require "y2country/debian_locales"
require "y2country/language_dbus"

Yast.import "Language"

describe "Language on Debian", debian: true do
  let(:dir) { Dir.mktmpdir }
  let(:locale_gen) { File.join(dir, "locale.gen") }

  before do
    supported = File.join(dir, "SUPPORTED")
    File.write(supported, "en_US.UTF-8 UTF-8\nfr_FR.UTF-8 UTF-8\nde_DE.UTF-8 UTF-8\n" \
      "fr_BE.UTF-8 UTF-8\nca_ES.UTF-8@valencia UTF-8\naa_ER@saaho UTF-8\nfr_FR ISO-8859-1\n")
    locales_dir = File.join(dir, "locales")
    FileUtils.mkdir_p(locales_dir)
    File.write(File.join(locales_dir, "fr_BE"), "LC_IDENTIFICATION\ntitle      \"French locale for Belgium\"\n" \
      "language   \"French\"\nterritory  \"Belgium\"\nEND LC_IDENTIFICATION\n" \
      "LC_ADDRESS\ncountry_name \"Belgique\"\nlang_name \"fran<U00E7>ais\"\nEND LC_ADDRESS\n")
    zone_tab = File.join(dir, "zone.tab")
    File.write(zone_tab, "# comment\nBE\t+5050+00420\tEurope/Brussels\nFR\t+4852+00220\tEurope/Paris\n")
    stub_const("Y2Country::DebianLocales::SUPPORTED", supported)
    stub_const("Y2Country::DebianLocales::LOCALE_GEN", locale_gen)
    stub_const("Y2Country::DebianLocales::LOCALES_DIR", locales_dir)
    stub_const("Y2Country::DebianLocales::ZONE_TAB", zone_tab)
    Y2Country::DebianLocales.reset
    allow(Yast::Execute).to receive(:on_target!)
  end

  after do
    FileUtils.rm_rf(dir)
    Y2Country::DebianLocales.reset
  end

  describe Y2Country::DebianLocales do
    it "converts YaST codes and locale names" do
      expect(described_class.locale_for("fr_FR")).to eq("fr_FR.UTF-8")
      expect(described_class.locale_for("ca_ES@valencia")).to eq("ca_ES.UTF-8@valencia")
      expect(described_class.lang_for("ca_ES.UTF-8@valencia")).to eq("ca_ES@valencia")
      expect(described_class.locale_for("aa_ER@saaho")).to eq("aa_ER@saaho")
    end

    it "lists every UTF-8 locale of glibc" do
      expect(described_class.available).to contain_exactly(
        "en_US", "fr_FR", "de_DE", "fr_BE", "ca_ES@valencia", "aa_ER@saaho"
      )
    end

    it "takes the names of a language from its glibc definition" do
      expect(described_class.names("fr_BE")).to eq(english: "French (Belgium)", native: "Français (Belgique)")
      expect(described_class.names("de_DE")).to eq(english: "de_DE", native: "de_DE")
      File.write(File.join(dir, "locales", "ca_ES@valencia"), "language   \"Catalan\"\nterritory  \"Spain\"\n")
      expect(described_class.names("ca_ES@valencia")[:english]).to eq("Catalan (Spain, valencia)")
    end

    it "writes a Latin name in plain ASCII for the text mode" do
      expect(described_class.ascii_name("Français (Belgique)")).to eq("Francais (Belgique)")
      expect(described_class.ascii_name("Deutsch (Österreich)")).to eq("Deutsch (Osterreich)")
      expect(described_class.ascii_name("Norsk bokmål (Norge)")).to eq("Norsk bokmal (Norge)")
      expect(described_class.ascii_name("Føroyskt (Føroyar)")).to eq("Foroyskt (Foroyar)")
      expect(described_class.ascii_name("polski (Polska) ł")).to eq("polski (Polska) l")
    end

    it "has no ASCII name for other alphabets" do
      expect(described_class.ascii_name("русский (Россия)")).to be_nil
      expect(described_class.ascii_name("日本語")).to be_nil
    end

    it "takes the time zone of the country from zone.tab" do
      expect(described_class.timezone("fr_BE")).to eq("Europe/Brussels")
      expect(described_class.timezone("eo")).to be_nil
    end

    it "lists the enabled UTF-8 locales" do
      File.write(locale_gen, "# fr_FR.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\nfr_FR ISO-8859-1\n")
      expect(described_class.enabled).to eq(["en_US"])
    end

    describe ".write" do
      before do
        File.write(locale_gen, "# This file lists locales\n# de_DE.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\n")
      end

      it "uncomments or appends the wanted locales and runs locale-gen" do
        expect(Yast::Execute).to receive(:on_target!).with("locale-gen")
        described_class.write(["en_US", "de_DE", "fr_FR"])
        expect(File.read(locale_gen)).to eq(
          "# This file lists locales\nde_DE.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\nfr_FR.UTF-8 UTF-8\n"
        )
      end

      it "comments out the removed locales" do
        described_class.write(["de_DE"], removed: ["en_US"])
        expect(File.read(locale_gen)).to include("# en_US.UTF-8 UTF-8\n")
      end

      it "does not run locale-gen when nothing changes" do
        expect(Yast::Execute).to_not receive(:on_target!)
        described_class.write(["en_US"])
      end

      it "returns the languages glibc does not support, without writing them" do
        expect(described_class.write(["en_US", "xx_XX"])).to eq(["xx_XX"])
        expect(File.read(locale_gen)).to_not include("xx_XX")
      end
    end
  end

  describe "Y2Country.read_locale_conf" do
    it "reads /etc/default/locale" do
      file = File.join(dir, "locale")
      File.write(file, "#  File generated by update-locale\nLANG=\"fr_FR.UTF-8\"\nLANGUAGE=\"fr_FR:fr\"\n")
      expect(Y2Country.read_debian_locale_file(file)).to eq(
        "LANG" => "fr_FR.UTF-8", "LANGUAGE" => "fr_FR:fr"
      )
    end
  end

  describe Yast::Language do
    subject { Yast::Language }

    before do
      subject.GetLanguagesMap(true)
      File.write(locale_gen, "en_US.UTF-8 UTF-8\nde_DE.UTF-8 UTF-8\n")
      subject.languages = "en_US,de_DE"
      subject.QuickSet("en_US")
      subject.Read(false)
      subject.instance_variable_set(:@localed_conf, "LANG" => "en_US.UTF-8", "LANGUAGE" => "en_US:en")
      allow(subject).to receive(:readonly).and_return(false)
    end

    it "offers the Debian locales missing from the YaST list" do
      selection = subject.Selection
      expect(selection["fr_BE"]).to eq(["Français (Belgique)", "Francais (Belgique)", "French (Belgium)"])
      expect(selection).to include("fr_FR", "aa_ER@saaho")
      expect(subject.GetLang2TimezoneMap(false)["fr_BE"]).to eq("Europe/Brussels")
    end

    def primary_labels
      allow(subject).to receive(:GetTextMode).and_return(true)
      subject.GetLanguageItems(:primary).map do |item|
        [item.params[0].params[0], item.params.find { |p| p.is_a?(String) }]
      end.to_h
    end

    it "shows the English and the ASCII native names of a Debian locale in text mode" do
      expect(primary_labels["fr_BE"]).to eq("French (Belgium) - Francais (Belgique)")
    end

    it "shows a name once when the English and native names are the same" do
      expect(primary_labels["aa_ER@saaho"]).to eq("aa_ER@saaho")
    end

    it "writes the exact glibc locale name" do
      subject.Set("ca_ES@valencia")
      subject.languages = "ca_ES@valencia"
      allow(Y2Country::DebianLocales).to receive(:write).and_return([])
      expect(Yast::Execute).to receive(:on_target!).with(
        ["/usr/bin/localectl", "set-locale", "LANG=ca_ES.UTF-8@valencia", "LANGUAGE=ca_ES:ca"]
      )
      subject.Save
    end

    it "has no language packages to install" do
      subject.languages = "en_US,fr_FR"
      expect(subject.PackagesModified).to eq(false)
    end

    it "generates the new locales, keeps the previous primary one" do
      subject.Set("fr_FR")
      subject.languages = "fr_FR"
      expect(Y2Country::DebianLocales).to receive(:write)
        .with(["fr_FR"], removed: ["de_DE"]).and_return([])
      subject.Save
    end

    it "sets LANG and LANGUAGE with localectl" do
      subject.Set("fr_FR")
      subject.languages = "fr_FR,en_US"
      allow(Y2Country::DebianLocales).to receive(:write).and_return([])
      expect(Yast::Execute).to receive(:on_target!).with(
        ["/usr/bin/localectl", "set-locale", "LANG=fr_FR.UTF-8", "LANGUAGE=fr_FR:fr"]
      )
      subject.Save
    end
  end
end
