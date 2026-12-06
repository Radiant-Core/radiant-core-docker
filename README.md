# Radiant Core Docker image

`radiantd` and `radiant-cli` built from a signed [Radiant Core](https://github.com/Radiant-Core/Radiant-Core) release tag, for `linux/amd64` and `linux/arm64`. Used by the [Radiant Core app for umbrelOS](https://github.com/Radiant-Core/umbrel-app-store), and usable on its own.

## How the source is checked

Radiant Core publishes no Linux arm64 binaries, so both architectures are built from source. The build clones the tag `v<version>` and stops unless the tag carries a valid signature by the Radiant Core release key in `keys/radiant-release.asc` (fingerprint `C605C872AF056272CE650E699D2480A97B05F3B4`, the key listed in `contrib/gitian-signing/keys.txt` of Radiant Core).

The image has `radiantd` and `radiant-cli` only: no GUI, no UPnP. The wallet and ZMQ are built in.

## Building

```sh
docker buildx build --platform linux/amd64 --build-arg RADIANT_VERSION=3.1.2 -t radiant-core:3.1.2 .
```

Releases are published to `ghcr.io/radiant-core/radiant-core:<version>` by the `Publish image` workflow (Actions > Publish image > version). It builds each architecture on a native runner, as a source build under emulation would take hours. A change to the image alone, on the same release, is published with a revision as `<version>-<revision>`. The workflow prints the digest of the multi-arch index, which the Umbrel app pins.

## Running

```sh
docker run -d --name radiant -v radiant-data:/data/radiant -p 7333:7333 \
  -e RPC_USER=radiant -e RPC_PASS=change-me ghcr.io/radiant-core/radiant-core:3.1.2
docker exec radiant radiant-cli -datadir=/data/radiant getblockchaininfo
```

The container runs as user 1000:1000 and keeps everything in `/data/radiant`.

| Variable | Default | Meaning |
|---|---|---|
| `RPC_USER`, `RPC_PASS` | required | RPC credentials |
| `RPC_ALLOW` | none | Extra `rpcallowip`, for example a Docker network such as `172.16.0.0/12` |
| `RPC_ALLOW_HOST` | none | Host names other containers use to reach RPC, separated by spaces. Radiant Core refuses a request whose `Host` header is a name it was not given (`rpcallowhost`), as a guard against DNS rebinding; addresses are always accepted |
| `RADIANT_NETWORK` | `main` | `main`, `test` or `regtest` |
| `P2P_PORT`, `RPC_PORT` | `7333`, `7332` | Ports |
| `ZMQ_PORT` | none | Publishes `hashblock` and `rawtx` notifications on this port, for indexers such as ElectrumX |
| `SETTINGS_FILE` | `/data/settings/settings.conf` | Settings written by a settings page, if the file exists |

`entrypoint.sh` writes `radiant.conf` from these at every start. Put your own settings in `user.conf` in the data directory; it is created once with `dbcache=1000` and then left alone.

`SETTINGS_FILE` is for the Settings page of the [dashboard](https://github.com/Radiant-Core/radiant-core-ui). Only `listen`, `maxconnections`, `maxuploadtarget`, `blocksonly`, `dbcache`, `maxmempool`, `txindex` and `prune` with whole-number values, and `externalip` as an IP address, are taken from it, and they take precedence over the same settings in `user.conf`.

ZMQ has no password: anyone who can reach the port receives the notifications. Never publish it; keep it to the network the indexer is on.

When `radiantd` is stopped over RPC (`radiant-cli stop`), the container starts it again with the current settings; that is how the settings page applies a change. To stop the node, stop the container.

## Licence

MIT, see [LICENSE](LICENSE). Radiant Core itself is MIT.
