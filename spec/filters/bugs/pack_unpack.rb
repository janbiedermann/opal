# NOTE: run npm run format-filters after changing this file
opal_filter "String#unpack" do
  fails "String#unpack with format 'P' calls #to_str to coerce the directives string" # no C pointers in Opal
  fails "String#unpack with format 'P' cannot unpack a string except from the same object that created it, or a duplicate of it" # no C pointers in Opal
  fails "String#unpack with format 'P' ignores whitespace in the format string" # no C pointers in Opal
  fails "String#unpack with format 'P' reads as many characters as specified" # no C pointers in Opal
  fails "String#unpack with format 'P' reads only as far as a NUL character" # no C pointers in Opal
  fails "String#unpack with format 'P' round-trips a string through pack and unpack" # no C pointers in Opal
  fails "String#unpack with format 'p' calls #to_str to coerce the directives string" # no C pointers in Opal
  fails "String#unpack with format 'p' cannot unpack a string except from the same object that created it, or a duplicate of it" # no C pointers in Opal
  fails "String#unpack with format 'p' ignores whitespace in the format string" # no C pointers in Opal
  fails "String#unpack with format 'p' round-trips a string through pack and unpack" # no C pointers in Opal
end

opal_filter "Array#pack" do
  fails "Array#pack with :buffer option returns specified buffer" # CRuby mutates the buffer String in place; Opal strings are immutable primitives
  fails "Array#pack with format 'J' with modifier '!' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '!' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '!' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '!' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '!' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '!' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '<' and '!' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '<' and '!' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '<' and '!' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '<' and '!' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '<' and '!' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '<' and '!' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '<' and '_' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '<' and '_' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '<' and '_' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '<' and '_' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '<' and '_' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '<' and '_' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '>' and '!' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '>' and '!' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '>' and '!' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '>' and '!' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '>' and '!' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '>' and '!' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '>' and '_' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '>' and '_' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '>' and '_' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '>' and '_' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '>' and '_' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '>' and '_' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '_' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '_' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '_' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '_' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '_' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'J' with modifier '_' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '!' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '!' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '!' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '!' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '!' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '!' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '<' and '!' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '<' and '!' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '<' and '!' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '<' and '!' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '<' and '!' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '<' and '!' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '<' and '_' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '<' and '_' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '<' and '_' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '<' and '_' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '<' and '_' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '<' and '_' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '>' and '!' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '>' and '!' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '>' and '!' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '>' and '!' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '>' and '!' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '>' and '!' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '>' and '_' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '>' and '_' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '>' and '_' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '>' and '_' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '>' and '_' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '>' and '_' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '_' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '_' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '_' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '_' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '_' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'L' with modifier '_' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'M' encodes a Float as a String" # Opal Float#to_s answers 1 for 1.0 (Float and Integer are one JS number)
  fails "Array#pack with format 'P' calls #to_str to coerce the directives string" # no C pointers in Opal
  fails "Array#pack with format 'P' ignores comments in the format string" # no C pointers in Opal
  fails "Array#pack with format 'P' ignores whitespace in the format string" # no C pointers in Opal
  fails "Array#pack with format 'P' produces as many bytes as there are in a pointer" # no C pointers in Opal
  fails "Array#pack with format 'P' round-trips a string through pack and unpack" # no C pointers in Opal
  fails "Array#pack with format 'P' with nil gives a null pointer" # no C pointers in Opal
  fails "Array#pack with format 'Q' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' with modifier '<' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' with modifier '<' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' with modifier '<' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' with modifier '<' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' with modifier '<' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' with modifier '<' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' with modifier '>' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' with modifier '>' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' with modifier '>' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' with modifier '>' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' with modifier '>' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'Q' with modifier '>' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '!' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '!' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '!' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '!' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '!' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '!' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '<' and '!' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '<' and '!' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '<' and '!' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '<' and '!' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '<' and '!' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '<' and '!' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '<' and '_' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '<' and '_' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '<' and '_' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '<' and '_' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '<' and '_' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '<' and '_' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '>' and '!' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '>' and '!' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '>' and '!' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '>' and '!' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '>' and '!' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '>' and '!' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '>' and '_' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '>' and '_' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '>' and '_' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '>' and '_' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '>' and '_' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '>' and '_' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '_' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '_' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '_' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '_' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '_' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'j' with modifier '_' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '!' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '!' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '!' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '!' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '!' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '!' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '<' and '!' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '<' and '!' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '<' and '!' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '<' and '!' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '<' and '!' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '<' and '!' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '<' and '_' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '<' and '_' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '<' and '_' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '<' and '_' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '<' and '_' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '<' and '_' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '>' and '!' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '>' and '!' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '>' and '!' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '>' and '!' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '>' and '!' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '>' and '!' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '>' and '_' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '>' and '_' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '>' and '_' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '>' and '_' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '>' and '_' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '>' and '_' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '_' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '_' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '_' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '_' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '_' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'l' with modifier '_' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'p' calls #to_str to coerce the directives string" # no C pointers in Opal
  fails "Array#pack with format 'p' ignores comments in the format string" # no C pointers in Opal
  fails "Array#pack with format 'p' ignores whitespace in the format string" # no C pointers in Opal
  fails "Array#pack with format 'p' produces as many bytes as there are in a pointer" # no C pointers in Opal
  fails "Array#pack with format 'p' round-trips a string through pack and unpack" # no C pointers in Opal
  fails "Array#pack with format 'p' with nil gives a null pointer" # no C pointers in Opal
  fails "Array#pack with format 'q' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' with modifier '<' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' with modifier '<' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' with modifier '<' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' with modifier '<' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' with modifier '<' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' with modifier '<' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' with modifier '>' calls #to_int to convert the pack argument to an Integer" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' with modifier '>' encodes all remaining elements when passed the '*' modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' with modifier '>' encodes the least significant 64 bits of a negative number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' with modifier '>' encodes the least significant 64 bits of a positive number" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' with modifier '>' encodes the number of array elements specified by the count modifier" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
  fails "Array#pack with format 'q' with modifier '>' ignores spaces between directives" # the spec's integer literals pass 2^53 and round to doubles when Opal parses them
end
