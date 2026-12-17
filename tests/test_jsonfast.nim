import std/[strutils, unittest]

import nimi/core/jsonfast

suite "fast JSON validator":
  test "accepts valid JSON values without allocation":
    for value in [
      "null", "true", "false", "0", "-0", "123", "-45.67e+8", "1E-3",
      "\"\"", "\"hello\"", "\"a\\n\\t\\u4f60\\u597d\\\"\"",
      "[]", "{}", "[1,2,3]", "{\"a\":1,\"b\":[true,null,\"x\"]}",
      " \n\t { \"k\" : -1.5 } \r\n", "[[[[1]]]]",
    ]:
      check isValidJsonFast(value)

  test "rejects malformed JSON":
    for value in [
      "", " ", "nul", "True", "01", "-", "+1", "1.", ".5", "1e", "1e+",
      "\"unterminated", "\"bad\x01control\"", "\"bad\\qescape\"",
      "\"bad\\u12zz\"", "[1,]", "{\"a\":}", "{\"a\":1,}", "{\"a\" 1}",
      "{\"a\":1}x", "[1] [2]", "{\"a\":1", "[1,2",
    ]:
      check not isValidJsonFast(value)

  test "guards recursion depth":
    let deep = repeat("[", 240) & repeat("]", 240)
    check not isValidJsonFast(deep)
    let ok = repeat("[", 40) & repeat("]", 40)
    check isValidJsonFast(ok)
