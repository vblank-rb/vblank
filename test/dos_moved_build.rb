# frozen_string_literal: true

# A SMALL GAME BUILT AS A BIG ONE IS: a flat DOS build with its code above 1 MB
# (DOS::Runtime::Flat, "Code above 1 MB"). The limit a build holds what is below the first
# megabyte to is given to DOS (conventional_bytes:), set just under what the game takes built
# plain. A test includes this.
module DOSMovedBuild
  DOS = VBlank::IR::Backends::DOS

  # How far under what a game takes built plain the limit is put. It must be more than the art
  # less what the loader adds, so the art alone moved is not enough, and less than the code
  # past the low part, so the code moved is.
  UNDER_PLAIN_BYTES = 2048

  # What a checked run needs to play a build made with a lowered limit.
  module MovedCartridge
    def initialize(conventional_bytes:, **options)
      super(**options)
      @conventional_bytes = conventional_bytes
    end

    private

    def cartridge_builder = DOS.new(conventional_bytes: @conventional_bytes)
  end

  # A checked run of a build made with a lowered limit.
  class MovedRun < DOS::CheckedRun
    include MovedCartridge
  end

  # What DOS loads of +exe+, in bytes: the header's count of pages, less the header itself.
  private def loaded_bytes(exe)
    last_page, pages, header_paragraphs = exe.bytes.unpack("@2vv@8v")
    (pages * 512) - (last_page.zero? ? 0 : 512 - last_page) - (header_paragraphs * 16)
  end

  # What the limit is worked out from: the build the test makes, with no limit put on it.
  private def plain_builder = DOS.new

  # What a build holds below the first megabyte, as the build counts it: what DOS loads and the
  # pictures after it, the save memory's first 32K left out.
  private def conventional_bytes_of(program)
    exe = plain_builder.build(program)
    extra_paragraphs = exe.bytes.unpack1("@10v")
    layout = VBlank::IR::SaveLayout
    save = ((layout.memory_of(program).size + 15) / 16) if layout.named_by?(program)
    loaded_bytes(exe) + ((extra_paragraphs - save.to_i) * 16)
  end

  private def limit_for(program, under: UNDER_PLAIN_BYTES)
    conventional_bytes_of(program) - under
  end

  # +program+ built with the code moved, or a failure that says it was not.
  private def moved_build(program, limit: limit_for(program))
    exe = DOS.new(conventional_bytes: limit).build(program)
    low_end = DOS::Runtime::Flat::LOW_END
    assert exe.built.labels.key?(low_end), "the build kept its code below 1 MB"
    exe
  end
end
