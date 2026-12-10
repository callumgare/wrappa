#!/bin/sh
trap '' TERM
touch "$HOME/ready"
while :; do sleep 0.1; done
