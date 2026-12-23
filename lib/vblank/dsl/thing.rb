# frozen_string_literal: true

module VBlank
  module DSL
    # One thing in an Array
    #
    # Each thing of an Array of Structs has the fields its `Struct` gives it. Where the Struct says
    # `drawn_as`, the thing also has a picture on the screen, and the words told here. Its picture
    # gives it a box, so it answers the tests a sprite does too: Bounds#overlaps?,
    # Bounds#off_screen? and the other edge tests. Write these words inside a walk of the Array,
    # as `balls.each do |ball|`. To take a thing out, use `delete_if` or `shift` on the Array.
    #
    # `Thing` is only the name of this page. A game never writes it: its `Struct` makes each thing,
    # as `Ball.new(40, 8)` makes one ball.
    #
    # ```ruby
    # balls.each do |ball|
    #   ball.move :right, by: 2
    #   hits += 1 if ball.overlaps?(hero)
    #   ball.face :left if ball.x > 200
    # end
    # balls.delete_if { |ball| ball.off_screen? }
    # ```
    #--
    # A thing is a slot of the pool the build makes (DSL::Pool::Instance), so these words'
    # methods, and their comments, are that class's. test/published_comments.rb puts them on this
    # page. See DSL::ArrayOfThings.
    #++
    module Thing
    end
  end
end
