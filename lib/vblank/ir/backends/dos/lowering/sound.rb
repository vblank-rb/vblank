# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        class Lowering
          ### Sound, lowered for a PC
          #
          # Each sound statement writes the registers its entry of the interpreter's sound log
          # means (ChipWrites) to the AdLib one by one (Runtime::Sound, rt_opl_write), and
          # then the entry's number added to the program's own sound log (rt_sound_log), which a run reads
          # back as the interpreter's words (#sound_entries). Mixed into Lowering.
          module Sound
            STATEMENT_KINDS = %i[enable_sound beep play_song stop_music play_from_list hold_music play_sound_effect].freeze

            # Whether +program+ makes any sound this build plays.
            def self.used_by?(program) = program.walk.any? { |node| STATEMENT_KINDS.include?(node.kind) }

            # Whether +program+ plays songs, and so carries their table and their player (Runtime::Music).
            def self.songs?(program) = program.walk.any? { |node| %i[play_song stop_music play_from_list hold_music play_sound_effect].include?(node.kind) }

            # Whether +program+ plays songs and sets how loud its music is, and so its player follows the music volume.
            def self.follows_level?(program) = songs?(program) && DOS::Music.follows_level?(program)

            # What the program's notes do while they hold, which the player moves on (Runtime::Music::Changes).
            def self.changes_of(program)
              return Runtime::Music::NO_CHANGES unless songs?(program)

              Runtime::Music::Changes.new(wobbles: DOS::Music.wobbles?(program), slides: DOS::Music.slides?(program),
                                           shapes: DOS::Music.steps_shapes?(program),
                                           swells: DOS::Music.swells?(program))
            end

            # How many sound effects the program declares, or 0 for a program with no songs.
            def self.effect_count(program) = songs?(program) ? IR::Tunes.effects(program).uniq.size : 0

            # The timer the game's sound effects tick on, or nil for effects that count frames
            # (IR::Tunes.effect_clock_step and IR::Tunes.effect_tempo_step).
            def self.effect_timer(program)
              return unless effect_count(program).positive?

              clock_step = IR::Tunes.effect_clock_step(program, program.described_console) or return nil
              Runtime::Effects::Timer.new(clock_step: clock_step, tempo_step: IR::Tunes.effect_tempo_step(program))
            end

            # What a game's songs make of the chip writes (ChipWrites::Voicing), for any program.
            def self.voicing_for(program, music = nil)
              unless songs?(program)
                return ChipWrites::NO_VOICING unless program.main_volume

                return ChipWrites::Voicing.new(main_volume: program.main_volume)
              end

              music ||= DOS::Music.new(program)
              ChipWrites::Voicing.new(parts: music.parts, effects: music.effect_names, follows_level: music.follows_level?,
                                      main_volume: program.main_volume)
            end

            # Where the songs' table is in the art segment, or nil for a program with no songs.
            attr_reader :music_table_at

            # Every entry of the sound log the program can write, by the number it writes.
            def sound_entries = @sound_entries.dup

            private

            def prepare_sound
              @sound_entries = []
              @sound_entry_numbers = {}
              @music = DOS::Music.new(@program) if Sound.songs?(@program)
              @defined_sounds = @program.walk.select { |node| node.kind == :define_sound }.to_h { |node| [node.name, node.effect] }
            end

            def emit_sound_statement(node)
              case node.kind
              when :enable_sound then emit_enable_sound
              when :beep then emit_beep(node)
              when :play_song then emit_play_song(node)
              when :stop_music then emit_runtime_call("rt_music_stop")
              when :hold_music then emit_runtime_call(node.held ? "rt_music_hold" : "rt_music_release")
              when :play_from_list then emit_play_from_list(node)
              when :play_sound_effect then emit_play_sound_effect(node)
              else raise LoweringError, "no writer here for #{node.kind.inspect}"
              end
            end

            # Reference#exec_enable_sound.
            def emit_enable_sound = emit_sound_entry([:enabled, *@program.main_volume])

            # Reference#exec_beep: the beep resolved as the interpreter resolves it, struck, and then faded
            # by the runtime, a step of loudness every few 64ths of a second.
            def emit_beep(node)
              effect = VBlank::Audio::Sound.resolve_effect(node.tone, duty: node.duty, decay: node.decay,
                                                                      volume: node.volume, defined: @defined_sounds)
              emit_sound_entry([:beep, effect]) do
                emit_beep_takes_voice if @memory.reserved?(Runtime::Music::CHANGES_WALK)
                emit_runtime_call("rt_sound_fade_start", Build.int(effect.volume), Build.int(ChipWrites.fade_step(effect)),
                                  Build.int(ChipWrites.key_up_byte(effect)))
              end
            end

            # The game's own sound takes a voice, so the song's note there wobbles no more (Reference::Player#game_sound_on).
            # The beep sounds on a voice of its own here, but the song's note is not wobbled where the interpreter's is not.
            def emit_beep_takes_voice
              @asm.mov(:eax, Reference::Player::BEEP_CHANNEL)
              @asm.call("rt_music_stop_changes")
            end

            # Reference#exec_play_song: the song named, from the next frame or from here.
            def emit_play_song(node)
              raise NotMadeYet.new("A song that is sent after rows is something the DOS build does not make yet.", part: Music::PART) if node.sent_after_rows

              emit_runtime_call(node.this_frame ? "rt_music_play_now" : "rt_music_play", Build.int(@music.number(node.name)))
            end

            # Reference#exec_play_from_list: the song at the place the game works out, of the list.
            def emit_play_from_list(node)
              raise NotMadeYet.new("A song that is sent after rows is something the DOS build does not make yet.", part: Music::PART) if node.sent_after_rows

              emit_runtime_call(node.this_frame ? "rt_music_play_from_list_now" : "rt_music_play_from_list", node.which, Build.int(@music.list_number(node.name)))
            end

            # Reference#exec_play_sound_effect: the effect at the place the game works out, of the list.
            def emit_play_sound_effect(node)
              raise NotMadeYet.new("A sound effect that is sent after rows is something the DOS build does not make yet.", part: Music::PART) if node.sent_after_rows

              emit_runtime_call(node.this_frame ? "rt_sfx_play_now" : "rt_sfx_play", node.which, Build.int(@music.effect_list_number(node.name)))
            end

            # The table of the game's songs, written into the art segment (Runtime::Music reads it there), its
            # notes' sound-log entries numbered among the rest.
            def make_music_table
              return unless @music

              @music_table_at = @art.bytesize
              @art << @music.section(@music.words(sound_voicing) { |entry| sound_entry_number(entry) })
            end

            def sound_voicing = @sound_voicing ||= Sound.voicing_for(@program, @music)

            # +entry+'s writes, anything the block adds, then its number into the sound log.
            def emit_sound_entry(entry)
              ChipWrites.for_entry(entry, sound_voicing).each do |write|
                @asm.mov(:al, write.register)
                @asm.mov(:bl, write.value)
                @asm.call("rt_opl_write")
              end
              yield if block_given?
              @asm.mov(:eax, sound_entry_number(entry))
              @asm.call("rt_sound_log")
            end

            # The number the program's sound log keeps +entry+ as, the next one the first time.
            def sound_entry_number(entry) = @sound_entry_numbers[entry] ||= (@sound_entries << entry).size - 1
          end
        end
      end
    end
  end
end
