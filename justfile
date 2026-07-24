set shell := ["bash", "-euo", "pipefail", "-c"]

default:
    @just --list

resolve:
    swift package resolve

build:
    swift build

build-release:
    swift build -c release

test:
    swift test --parallel

check:
    swift package describe >/dev/null
    swift build
    swift test --parallel

clean:
    swift package clean
    rm -rf build dist

bootstrap:
    ./scripts/bootstrap.sh

bundle version="0.1.0":
    ./scripts/package.sh bundle "{{version}}"

dmg version="0.1.0":
    ./scripts/package.sh dmg "{{version}}"

pkg version="0.1.0":
    ./scripts/package.sh pkg "{{version}}"

install-user version="0.1.0":
    ./scripts/package.sh install-user "{{version}}"

sign version="0.1.0":
    ./scripts/package.sh sign "{{version}}"

notarize version="0.1.0":
    ./scripts/package.sh notarize "{{version}}"

release version="0.1.0":
    ./scripts/package.sh release "{{version}}"
