# Publishing

The first release of each package is manual, because registries only accept trusted publishing for packages that exist.

| Registry | First release |
|---|---|
| npm | `cd packages/js && npm login && npm publish --access public` |
| PyPI | Add a [pending publisher](https://pypi.org/manage/account/publishing/) for `release.yml`; no manual upload needed |
| pub.dev | `cd packages/dart && dart pub publish`, then enable automated publishing with tag pattern `v{{version}}` |
| Packagist | Submit the repository URL at [packagist.org](https://packagist.org/packages/submit) |
| Go | `git tag packages/go/v0.1.0 && git push origin packages/go/v0.1.0` |
| Docker (GHCR) | Automatic; make the package public after the first run |

Later releases: update the version in `packages/js/package.json`, `packages/python/pyproject.toml`, `packages/python/mohazab/__init__.py` and `packages/dart/pubspec.yaml`, then push the tags `v1.2.3` and `packages/go/v1.2.3`.
