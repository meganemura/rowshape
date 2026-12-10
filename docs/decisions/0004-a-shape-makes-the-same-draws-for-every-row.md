# 4. A shape makes the same draws for every row

## Context

`Rowshape::Hegel.rows` turns the choices of `Kinds.build`, `Order.times`, and `Count.build` into draws from a hegeltest test case. When a property fails, hegeltest shrinks the failure: it changes the draws of the failing case, a few at a time, and runs the body again on each attempt.

The draws a row made used to depend on the values it had drawn. An integer drew a boolean, and drew its value only when the boolean said so. A string drew a length, then one kind and one character for each character of that length. A JSON container drew a size, then one item for each. When a shrink changed one of those draws, every draw after it moved to another place, and the attempt read past the end of the draws the engine had kept. The engine counts such an attempt as an overrun and moves on, but the body has run up to that point.

Measured with `bench/property.rb --base 6f7f60c` on the library app's copy, Ruby 3.3.6, hegeltest 0.1.1, 5 derandomized seeds:

- The README's loan property ran its body 9,582 times before it reported, on every seed: 21 failures, 949 passes, and 8,612 overruns. It took 4.8 to 6.3 seconds.
- The README's initial property ran its body 5,094 to 5,129 times, in 12.6 to 12.9 seconds.

A minimal reproduction, with hegeltest alone: twenty items, each a boolean that gates an integer from 0 to 1,000, and a property that fails when their sum passes 3,000. It ran its body 12,314 times, 8,838 of them overruns. With both draws made every time, it ran 1,846 times, 837 of them overruns.

## Decision

**The class alone decides which draws a value makes, and their bounds.** A draw never depends on a value drawn before it. Where a bound came from an earlier draw, the draw is made against a fixed bound and cut to fit.

- `Draws#integer` draws its boolean and its value both, and takes the least value when the boolean is false. Half the draws still take the least, so the edge of a band is drawn as often as before.
- A string draws its length, its pad, its inner space, and its lead against fixed bounds (`SPAN`), one space character, and four characters (`PICKS`), each of which names a kind of the class and a character of that kind. A longer string repeats the four. The characters are integers, so half of them are the least of their kind.
- A listed word draws all eight letters and cuts them to its drawn length.
- A JSON container draws every item up to its largest size, and a value of any type from one integer: its parity a boolean, its digits a string.

`test/kinds_test.rb` and `test/order_test.rb` hold every kind, and the times of a row, to this: a value built with draws makes the same calls, with the same bounds, as the smallest value of its class.

## Consequences

- In the same runs, the loan property ran its body 774 times before it reported, in 0.48 to 0.73 seconds, and the initial property 671 to 691 times, in 0.11 to 0.12 seconds. The initial property builds its generator inside the body, so it gained from the cover a census now keeps, too. On every seed, both reported the rows they reported before.
- Of the 774 runs, 680 are still overruns. The engine's shrink passes delete runs of draws, and a row that makes a fixed number of draws for its class reads past the shorter sequence. A row draws its shape first, and a shape of another class makes other draws, so a change of shape still moves the draws after it.
- A drawn string holds at most four distinct characters besides its spaces, and one kind of space. A class says only which kinds of character a string holds, so the strings stay inside their class.
- Through picks rather than integers, the string characters made the loan property shrink to a member with two loans, one of which did not fail. That is one measurement on one property, and the reason the characters are integers.
- With a fixed seed, the seeded test of the refused shape drew 89 refused rows and 44 zeros in 200, where it drew 54 and 13 before. Its bounds, 40 and 8, still hold.
