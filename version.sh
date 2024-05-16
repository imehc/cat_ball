#!/bin/bash
version=$(grep '^version:' pubspec.yaml | cut -d ' ' -f 2)
git tag -a "v$version" -m "chore: release v$version"
git push origin "v$version"