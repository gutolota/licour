#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
v=LicourApp/Features/Library/LibraryView.swift
a=LicourApp/App/LicourApp.swift
if grep -nF 'WineCX • DXMT' "$a"; then exit 1; fi
if grep -nE 'Games detected through Steam|Recipes loaded from:|Prepare an owned Steam game|Games & Recipes Library' "$v"; then exit 1; fi
grep -Fq 'DisclosureGroup("Profiles & Recipes")' "$v"
grep -Fq 'GameBottleMenu(appState: appState, game: game)' "$v"
grep -Fq 'appState.launchInstalledGame(game)' "$v"
u=LicourApp/App/LicourAppState.swift
grep -Fq 'gameStorageMode' "$u"
grep -Fq 'withIdleBottles(source, target)' "$u"
grep -Fq 'seedInstalledGame()' "$u"
grep -Fq 'Picker("Game storage"' "$v"
grep -Fq 'gameStorageMode' "$v"
if grep -Fq 'reuseGameFiles' "$u" "$v"; then exit 1; fi
grep -Fq 'Button("Prepare Files")' "$v"
if grep -Fq 'job.waitAndPrepare()' "$u"; then exit 1; fi
grep -Fq 'appState.bundledD3DMetal' "$v"
echo 'Library presentation contract OK'
