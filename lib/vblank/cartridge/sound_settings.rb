# frozen_string_literal: true

module VBlank
  module Cartridge
    # The rates `sound: { mix_rate: }` takes, in samples a second.
    MIX_RATES_HZ = (1000..65_536)

    # How all of a game's sound is played, as it is set where the game is named:
    #
    #   VBlank.game "PONG", consoles: %i[gba], sound: { main_volume: 0.5 } do
    #
    # A game that plays a sound has its sound on, so neither setting is needed. Either can be given
    # by console (ByConsole), `sound: { main_volume: { gba: 0.5, snes: 0.75 } }`, and a build that
    # no key names plays as if the game gave none. Each is held as { key => value }, empty where
    # the game gives none.
    #
    # * `mix_rate:` - how many samples a second the recordings are mixed at, from 1000 to 65536.
    #   A game that names it gets that rate, or the nearest one the console keeps. Left out, the
    #   mix runs at the rate most recordings were made at.
    # * `main_volume:` - how loud everything the game plays is, songs and effects alike: a whole
    #   number from 0 to 127, or a share of that from 0.0 to 1.0. Left out, the chip plays at its
    #   loudest. A console whose sound chip has no main volume refuses it, so a game for such a
    #   console and others names the others.
    #--
    # A port whose recordings' rates come from its data pack names the rate its original mixed
    # at (most Advance games set one in their sound driver), since a build that reads the pack
    # as the game starts cannot work one out from rates it does not know. See
    # IR::Mixing.requested_rate. A sound chip with a main volume scales its whole mix by it,
    # after each voice's own volume, as a port's original sound driver sets it once.
    #++
    SoundSettings = Data.define(:main_volume, :mix_rate) do
      # +given+ as SoundSettings: one already, a Hash of settings, or nil for none. A friendly
      # error for anything else.
      def self.refuse_unusable!(given)
        return given if given.is_a?(self)

        given = {} if given.nil?
        refuse_what_is_no_setting!(given)
        new(main_volume: by_console(given, :main_volume) { |volume| main_volume_steps!(volume, given) },
            mix_rate: by_console(given, :mix_rate) { |rate| mix_rate!(rate, given) })
      end

      # Whether `sound:` takes +name+ with +value+.
      def self.takes?(name, value)
        refuse_unusable!({ name => value })
        true
      rescue ArgumentError
        false
      end

      def self.by_console(given, name, &)
        Ractor.make_shareable(ByConsole.by_key(given[name], "sound: #{given.inspect}", &))
      end

      # The settings of a build for +console+, each a plain number, or nil where it has none.
      def on_build(console:, for_computer:)
        with(**to_h.transform_values { |by_key| ByConsole.value_on_build(by_key, console: console, for_computer: for_computer) })
      end

      # The first console a setting names that is not one of +consoles+, or nil.
      def console_outside(consoles) = to_h.values.filter_map { |by_key| ByConsole.console_outside(by_key, consoles) }.first

      def self.refuse_what_is_no_setting!(given)
        takes = "`sound:` takes main_volume: and mix_rate:, as in `sound: { main_volume: 0.5 }`."
        raise ArgumentError, "`sound: #{given.inspect}` is not a sound setting. #{takes}" unless given.is_a?(Hash)

        unknown = (given.keys - members).first or return
        name = unknown.is_a?(Symbol) ? "#{unknown}:" : unknown.inspect
        raise ArgumentError, "`sound:` does not take #{name}. #{takes}"
      end

      # +volume+ as the whole number of steps the program keeps: a whole number as it is, a share of
      # the loudest rounded to the nearest step. +given+ is all of `sound:`, for the error.
      def self.main_volume_steps!(volume, given)
        loudest = VBlank::Audio::Sound::MAIN_VOLUME_LOUDEST
        case volume
        when Integer then return volume if volume.between?(0, loudest)
        # Not `between?`, which raises Ruby's own error for Float::NAN.
        when Float, Rational then return (volume * loudest).round if volume >= 0 && volume <= 1
        end

        raise ArgumentError, "`sound: { main_volume: #{given[:main_volume].inspect} }` is not a main volume. " \
                             "Give a whole number from 0 to #{loudest}, or a share from 0.0 to 1.0."
      end

      def self.mix_rate!(rate, given)
        return rate if rate.is_a?(Integer) && rate.between?(MIX_RATES_HZ.first, MIX_RATES_HZ.last)

        raise ArgumentError, "`sound: { mix_rate: #{given[:mix_rate].inspect} }` is not a rate the sound can be mixed at. " \
                             "Give a whole number of samples a second from #{MIX_RATES_HZ.first} to #{MIX_RATES_HZ.last}."
      end

      private_class_method :refuse_what_is_no_setting!, :by_console, :main_volume_steps!, :mix_rate!
    end
  end
end
