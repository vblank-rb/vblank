# frozen_string_literal: true

require "test_helper"

# The library keeps some settings for a while on one thread or Ractor. One that changes what a
# read of a game gives or says stops that read from being shared (Cartridge::ReadOverrides), and a
# new one that nobody adds there would let a Ractor take another's read. So every key the library
# keeps on a thread or a Ractor is listed here, as one kind or the other, and a new key fails this
# test until it is.
class TestReadOverrides < Minitest::Test
  # The keys of the settings ReadOverrides asks after, by file.
  OVERRIDE_KEYS = Ractor.make_shareable({
    "console/answers/answer.rb" => %w[:vblank_lifted_refusals],
    "graphics/image.rb" => %w[GIVEN_ADAPTER_KEY],
    "ir/backends/snes/effect_wake_cost.rb" => %w[PASSED_OVER],
    "logger.rb" => %w[:vblank_logger :vblank_default_logger],
    "original/files_read.rb" => %w[RECORDING],
    "original/game.rb" => %w[COPIES_HIDDEN_KEY],
    "original/pack_cache.rb" => %w[:vblank_pack_cache_default],
    "ruby_compiler.rb" => %w[:ruby_compiler_keeping_calls],
    "ruby_compiler/known_seed.rb" => %w[:vblank_known_seed_forced :vblank_known_seed_folder],
    "ruby_compiler/setup_notice.rb" => %w[:vblank_setup_notice_seconds],
  })

  # Every other key: what a build or a playing keeps for itself, a cache of something that does
  # not differ between Ractors, or what was declared as a file loaded.
  OTHER_KEYS = Ractor.make_shareable({
    "audio/two_operator_sound.rb" => %w[:vblank_two_operator_recordings],
    "bots/bot.rb" => %w[COLLECTING_KEY],
    "builder/session.rb" => %w[KEY],
    "cartridge/game.rb" => %w[:vblank_registered_games :vblank_evaluated_games :vblank_checked_reads_asked],
    "cartridge/shared_reads.rb" => %w[READING],
    "diagnostics/emulator.rb" => %w[:vblank_core_digests],
    "diagnostics/fast_fourier.rb" => %w[:fast_fourier_orders :fast_fourier_turns],
    "dsl/scene.rb" => %w[GAME_KEY CLASS_KEY],
    "graphics/image.rb" => %w[:vblank_image_adapter],
    "graphics/menu_font.rb" => %w[:vblank_menu_font],
    "ir/backends/genesis/headless_run.rb" => %w[:genesis_pixel_to_color],
    "ir/backends/run_comparison.rb" => %w[:picture_check_pixels],
    "ir/remembered.rb" => %w[:vblank_remembered],
    "live/build_inputs.rb" => %w[QUIET],
    "live/sdl.rb" => %w[:vblank_sdl_bindings],
    "messages/build_stats.rb" => %w[CURRENT],
    "messages/phase_log.rb" => %w[OPEN],
    "original/files_read.rb" => %w[READ_HERE UNRECORDED],
    "original/plain_unpacking.rb" => %w[OFF ANY_BUILDER STOPPED_FOR switch], # either way gives the same bytes
    "original/routine_build.rb" => %w[PACKS KEPT MADE PLAYED],
    "playthroughs/playthrough.rb" => %w[:vblank_registered_playthroughs],
    "ruby_compiler.rb" => %w[KEPT :vblank_building :vblank_compiled_builds],
    "ruby_compiler/array_settings.rb" => %w[TABLE],
    "ruby_compiler/array_walks.rb" => %w[:vblank_ruby_compiler_array_walks],
    "ruby_compiler/build_place.rb" => %w[WALKED READING],
    "ruby_compiler/clamps.rb" => %w[:vblank_ruby_compiler_clamps],
    "ruby_compiler/game_files.rb" => %w[:ruby_compiler_game_scans],
    "ruby_compiler/handed_blocks.rb" => %w[:vblank_ruby_compiler_handed_blocks :vblank_ruby_compiler_handed_reads
                                           :vblank_ruby_compiler_symbol_calls :vblank_ruby_compiler_method_calls],
    "ruby_compiler/initialize_watch.rb" => %w[WATCH Source::BUILD_MEMO],
    "ruby_compiler/kept_traces.rb" => %w[TRACES],
    "ruby_compiler/machine_reads.rb" => %w[WATCHING :vblank_machine_reads_logged],
    "ruby_compiler/outside_changes.rb" => ['#{key.inspect}'], # the name of a variable of the game's own, in words
    "ruby_compiler/reading_verbs.rb" => %w[:ruby_compiler_reading_files],
    "ruby_compiler/seed_watch.rb" => %w[IN_SETUP],
    "ruby_compiler/setup_watch.rb" => %w[RUNNING],
    "ruby_compiler/source.rb" => %w[BUILD_MEMO :ruby_compiler_parsed_files :ruby_compiler_parsed_programs
                                    :ruby_compiler_attribute_calls :ruby_compiler_range_lines],
    "ruby_compiler/unseen_hook.rb" => %w[WATCH :vblank_unseen_hook_modules],
    "testing/cartridge_cache.rb" => %w[:vblank_cartridge_cache :vblank_cartridge_cache_keys],
    "testing/cartridge_run.rb" => %w[:vblank_console_cartridges],
    "testing/checked_player.rb" => %w[LEFT_OUT],
    "testing/in_ractors.rb" => [':vblank_constant_reset', ':"#{self}.#{name}"'],
    "testing/play.rb" => %w[:vblank_games_read_to_play],
    "testing/sliced_tests.rb" => %w[:vblank_sliced_games],
  })

  # A key as the library writes it: Thread.current[KEY], Ractor.current[:name], Fiber[KEY],
  # thread_variable_get(KEY), Ractor.store_if_absent(:name).
  KEY = /(?:\bThread\.current|\bRactor\.current|\bFiber|\bRactor)\[\s*([^\]]+?)\s*\]|(?:thread_variable_(?:get|set)|\bRactor\.store_if_absent)\(\s*([^,)]+)/

  def test_every_key_the_library_keeps_on_a_thread_or_ractor_is_listed
    listed = OVERRIDE_KEYS.merge(OTHER_KEYS) { |_, overrides, others| overrides + others }

    assert_equal listed.transform_values(&:sort).sort.to_h, keys_of_library,
                 "A key of the library's own is new or gone. If what it keeps can change what a read of a game " \
                 "gives or says, ask after it in Cartridge::ReadOverrides and list it in OVERRIDE_KEYS; if not, " \
                 "list it in OTHER_KEYS."
  end

  # The keys in each file of the library, its builds' runtimes apart: those run in a built game.
  private def keys_of_library
    folder = VBlank.root.join("lib", "vblank").to_s
    Dir.glob("**/*.rb", base: folder).sort.filter_map do |file|
      next if file.match?(%r{\Air/backends/[a-z0-9]+/runtime/})

      code = File.readlines(File.join(folder, file), encoding: Encoding::UTF_8).reject { _1.lstrip.start_with?("#") }.join
      keys = code.scan(KEY).map { _1.compact.first }.uniq.sort
      [file, keys] unless keys.empty?
    end.to_h
  end
end
