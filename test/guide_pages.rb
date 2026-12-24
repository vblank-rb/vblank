# frozen_string_literal: true

require "test_helper"

# The pages under guides/, read as their tests run them: every fenced block in the order of the
# page. The tests find each block by its language, `ruby`, `sh` or `text`, and read a `ruby` one
# by its first line:
#
# - `ruby` that starts `# FILE`: a whole file of the reader's project.
# - `ruby` that starts `# in FILE`: some of the lines of a file the reader has already.
# - `ruby` with neither: the body of a game block, as PLAIN_RUBY.md's are.
# - `sh`: commands, run in the order of the page, one a line; a long one goes on after a `\`.
# - `text`: what the last command of the `sh` block before it prints.
module GuidePages
  FOLDER = VBlank.root.join("guides")

  # +path+ is the file a `ruby` block names, and +partial+ whether it shows only some lines of it.
  # +after+ is the first line of text under the block.
  Fence = Data.define(:language, :marker, :body, :line, :after) do
    def header = body.lines.first.to_s.match(/\A# (in )?([\w\/.-]+\.rb)\s*$/)

    def path = header&.[](2)

    def partial? = !header&.[](1).nil?
  end

  # Frozen, so that a test made for a page can run in a Ractor.
  def self.pages = Ractor.make_shareable(Dir.glob(FOLDER.join("*.md").to_s).sort)

  def self.fences(text)
    lines = text.lines
    found = []
    index = 0
    while index < lines.length
      unless lines[index].start_with?("```")
        index += 1
        next
      end
      language, *marker = lines[index].strip.delete_prefix("```").split
      start = index
      index += 1
      body = lines[index..].take_while { |line| !line.start_with?("```") }
      index += body.length + 1
      after = lines[index..].to_a.map(&:strip).find { |line| !line.empty? }
      found << Fence.new(language: language.to_s, marker: marker.join(" "), body: body.join, line: start + 2, after: after.to_s)
    end
    found
  end
end
