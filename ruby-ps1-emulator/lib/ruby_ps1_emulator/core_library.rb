# frozen_string_literal: true

module RubyPS1Emulator
  # WHERE THE EMULATOR ITSELF IS: Beetle PSX, built as a libretro core with the probe patch in
  # core/beetle-vblank-probe.patch, which lets this gem read the console's video RAM, the graphics
  # chip's display settings, the scratchpad and the processor's registers. A core built without the
  # patch hands none of those over, so it is refused rather than used.
  #
  # VBLANK_PS1_CORE names the library when it is set. Otherwise this gem's own build is used, which
  # `rake compile_core` in this gem's folder makes (see the Rakefile for the steps). The core is played
  # through the gem's C extension, which `rake compile` builds.
  #
  # The paths are frozen, so a Ractor worker may read them.
  module CoreLibrary
    SETTING = "VBLANK_PS1_CORE"
    BUILT = File.expand_path("../../core/build/mednafen_psx_libretro.so", __dir__).freeze
    NOT_BUILT = File.expand_path("../../NOT_BUILT", __dir__).freeze

    module_function

    # The path of the core, or a LoadError saying how to make one.
    def path(env = ENV)
      named = env[SETTING]
      return named if named && File.file?(named)
      return BUILT if File.file?(BUILT)

      raise LoadError, missing_message(named, not_built: (File.read(NOT_BUILT) if File.file?(NOT_BUILT)))
    end

    # What an install that could not build Beetle PSX leaves in NOT_BUILT (ext/vblank/emulator_builds.rb) is
    # repeated here, since RubyGems shows nothing an extension prints unless the build fails.
    def not_installed_message(reason)
      <<~MESSAGE
        A PlayStation program is played in Beetle PSX. This copy of VBlank was installed without it:

            #{reason.strip}

        To fix this, install what is missing, then run:

            gem pristine vblank
      MESSAGE
    end

    def missing_message(named, not_built: nil)
      return not_installed_message(not_built) if not_built && !named

      where = named ? "#{SETTING} names #{named}, and there is no file there." : "There is no Beetle PSX core built."
      <<~MESSAGE
        A PlayStation program is played in Beetle PSX, built as a libretro core with this gem's probe
        patch. #{where} To build it, run this in ruby-ps1-emulator/:

            rake compile_core

        It needs make, patch, tar and a C compiler. Or set #{SETTING} to a core that is built already.
      MESSAGE
    end

    # Why the C extension that plays the core did not load (+detail+, Ruby's own reason), and how to build it:
    # an install that could not build it says why in NOT_BUILT, and is fixed by `gem pristine vblank`.
    def extension_missing_message(detail, not_built: (File.read(NOT_BUILT) if File.file?(NOT_BUILT)))
      return not_installed_message(not_built) if not_built

      <<~MESSAGE
        A PlayStation program is played through ruby-ps1-emulator's C extension, and it is not
        built for this Ruby (#{detail}). To build it, run this in ruby-ps1-emulator/:

            rake compile

        It needs a C compiler.
      MESSAGE
    end
  end
end
