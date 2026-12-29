# Roadmap

Priorities may change; issues and pull requests are welcome.

## Beyond Debian

- [ ] System update per family, detected through `/etc/os-release`: Debian (existing),
      Fedora, Arch, openSUSE, Alpine
- [ ] System code moved to `lib/systeme.sh`, one function per family
- [ ] Cleanup of the matching package caches
- [ ] Tests in one container per family

## Later

- [ ] Services with a database (Immich, Nextcloud, Paperless-ngx): dump before the update
- [ ] Reverse proxies: check the configuration before the restart
- [ ] Notifications at the end of the run, only when something failed or needs you
- [ ] `acmechanic` option to install a systemd timer
- [ ] Remote digest for registries other than Docker Hub, without a download
