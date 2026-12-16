TERMUX_PKG_HOMEPAGE="https://flutter.dev"
TERMUX_PKG_DESCRIPTION="Google's UI toolkit for building apps for mobile, web and desktop from a single codebase"
TERMUX_PKG_LICENSE="BSD 3-Clause"
TERMUX_PKG_MAINTAINER="Gouranga Das Samrat <gouranga.das.khulna@gmail.com>"
TERMUX_PKG_VERSION="3.50.3"
TERMUX_PKG_SRCURL="git+https://github.com/flutter/flutter"
TERMUX_PKG_GIT_BRANCH="${TERMUX_PKG_VERSION}"
TERMUX_PKG_AUTO_UPDATE=true
TERMUX_PKG_UPDATE_VERSION_REGEXP='^\d+\.\d+\.\d+$'
TERMUX_PKG_DEPENDS="bash, dart-glibc, git-glibc, glibc-runner, unzip, which-glibc"
TERMUX_PKG_RECOMMENDS="chromium, gradle, openjdk-21"
TERMUX_PKG_BUILD_IN_SRC=true
TERMUX_PKG_EXCLUDED_ARCHES="arm, i686"
TERMUX_PKG_NO_STATICSPLIT=true
TERMUX_PKG_NO_DEVELSPLIT=true

_setup_host_dart() {
	local dart_build="${TERMUX_PKG_BUILDER_DIR}/../dart/build.sh"
	local version sha256
	version="$(sed -nE 's/^TERMUX_PKG_VERSION="?([^"]+)"?$/\1/p' "${dart_build}")"
	sha256="$(sed -nE 's/^_DART_SHA256_X86_64="?([0-9a-f]+)"?$/\1/p' "${dart_build}")"
	[[ -n "${version}" && -n "${sha256}" ]] || termux_error_exit "Could not read the dart version and checksum from ${dart_build}."

	local zip="${TERMUX_PKG_CACHEDIR}/dartsdk-${version}-linux-x64.zip"
	termux_download \
		"https://storage.googleapis.com/dart-archive/channels/stable/release/${version}/sdk/dartsdk-linux-x64-release.zip" \
		"${zip}" \
		"${sha256}"

	rm -rf "${TERMUX_PKG_TMPDIR}/host-dart"
	mkdir -p "${TERMUX_PKG_TMPDIR}/host-dart"
	unzip -q -d "${TERMUX_PKG_TMPDIR}/host-dart" "${zip}"
	export PATH="${TERMUX_PKG_TMPDIR}/host-dart/dart-sdk/bin:${PATH}"
	_DART_VERSION="${version}"
}

termux_step_make_install() {
	local flutter_home="${TERMUX_PREFIX}/opt/flutter"

	# The engine monorepo sources are not needed to run the tool.
	rm -rf "${TERMUX_PKG_SRCDIR}/engine" "${TERMUX_PKG_SRCDIR}/docs"

	mkdir -p "$(dirname "${flutter_home}")"
	rm -rf "${flutter_home}"
	cp -a "${TERMUX_PKG_SRCDIR}" "${flutter_home}"

	# The clone is detached at the release tag, flutter expects the stable channel branch.
	cd "${flutter_home}"
	git checkout --quiet -B stable
	# Flutter only accepts the .git form of the upstream URL.
	git remote set-url origin https://github.com/flutter/flutter.git
	# The tag-only clone has no refspec for branches, needed to track origin/stable.
	git config remote.origin.fetch "+refs/heads/stable:refs/remotes/origin/stable"
	git update-ref refs/remotes/origin/stable HEAD
	git branch --set-upstream-to=origin/stable stable

	# Dart for the build machine, only used to build the tool snapshot.
	local _DART_VERSION
	_setup_host_dart

	# The dart in this package and flutter's pinned dart_revision must share VM snapshot files.
	local dart_revision dart_repo="${TERMUX_PKG_TMPDIR}/dart-sdk-git"
	dart_revision="$(sed -nE "s/.*'dart_revision': '([0-9a-f]+)'.*/\1/p" "${flutter_home}/DEPS")"

	local -a snapshot_files=()
	local file
	for file in app_snapshot.{cc,h} dart.cc dart_api_impl.cc datastream.h image_snapshot.{cc,h} \
		object.{cc,h} raw_object.{cc,h} snapshot.{cc,h} symbols.{cc,h}; do
		snapshot_files+=("runtime/vm/${file}")
	done

	rm -rf "${dart_repo}"
	git init --quiet --bare "${dart_repo}"
	git -C "${dart_repo}" fetch --quiet --depth=1 --filter=blob:none \
		https://github.com/dart-lang/sdk.git "${dart_revision}" "refs/tags/${_DART_VERSION}:refs/tags/${_DART_VERSION}"
	if ! git -C "${dart_repo}" diff --quiet "${dart_revision}" "refs/tags/${_DART_VERSION}" -- "${snapshot_files[@]}"; then
		termux_error_exit "Flutter ${TERMUX_PKG_VERSION} pins dart revision ${dart_revision}, which is not snapshot compatible with dart ${_DART_VERSION}."
	fi
	rm -rf "${dart_repo}"

	# Resolve pub packages into the install dir so package_config.json paths are valid on device.
	cd "${flutter_home}/packages/flutter_tools"
	export PUB_CACHE="${flutter_home}/.pub-cache"
	dart pub upgrade --suppress-analytics --no-precompile

	# A kernel file is architecture independent, unlike an app-jit snapshot.
	mkdir -p "${flutter_home}/bin/cache"
	dart compile kernel \
		--packages=.dart_tool/package_config.json \
		--output="${flutter_home}/bin/cache/flutter_tools.snapshot" \
		bin/flutter_tools.dart

	# Stamps make bin/internal/shared.sh skip pub upgrade and snapshot compilation on device.
	cd "${flutter_home}"
	echo "$(git rev-parse HEAD):" > bin/cache/flutter_tools.stamp
	touch packages/flutter_tools/pubspec.lock
	ln -sfn "${TERMUX_PREFIX}/lib/dart-sdk" bin/cache/dart-sdk
	cp bin/internal/engine.version bin/cache/engine-dart-sdk.stamp

	mkdir -p "${TERMUX_PREFIX}/bin"
	ln -sf ../opt/flutter/bin/flutter "${TERMUX_PREFIX}/bin/flutter"
}

termux_step_create_debscripts() {
	# Remove the runtime state (cache, downloaded engine artifacts) created after install.
	{
		echo "#!${TERMUX_PREFIX_CLASSICAL}/bin/sh"
		echo "rm -rf \"${TERMUX_PREFIX}/opt/flutter\""
	} > postrm
	chmod 0755 postrm
}
