#!/bin/sh
{
  if [ -n "$WRAPPA_LAUNCH" ]; then echo set; else echo unset; fi
  printf '%s\n' "$WRAPPA_TEST_GIVEN" "$HOME"
} > "$HOME/env.txt"
