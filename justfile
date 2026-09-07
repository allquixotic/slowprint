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
    ./scripts/check.sh

clean:
    swift package clean
    rm -rf .build/slowprint-packaging build dist

bootstrap:
    ./scripts/bootstrap.sh

bundle version="0.1.10":
    ./scripts/package.sh bundle "{{version}}"

dmg version="0.1.10":
    ./scripts/package.sh dmg "{{version}}"

pkg version="0.1.10":
    ./scripts/package.sh pkg "{{version}}"

install-user version="0.1.10":
    ./scripts/package.sh install-user "{{version}}"

sign version="0.1.10":
    ./scripts/package.sh sign "{{version}}"

notarize version="0.1.10":
    ./scripts/package.sh notarize "{{version}}"

release version="0.1.10":
    ./scripts/package.sh release "{{version}}"
