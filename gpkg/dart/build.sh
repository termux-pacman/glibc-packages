TERMUX_PKG_HOMEPAGE="https://dart.dev/"
TERMUX_PKG_DESCRIPTION="Dart is a general-purpose programming language"
TERMUX_PKG_LICENSE="BSD 3-Clause"
TERMUX_PKG_LICENSE_FILE="dart-sdk/LICENSE"
TERMUX_PKG_MAINTAINER="Gouranga Das Samrat <gouranga.das.khulna@gmail.com>"
TERMUX_PKG_VERSION="3.14.4"
TERMUX_PKG_DEPENDS="glibc, gcc-libs-glibc"
TERMUX_PKG_EXCLUDED_ARCHES="arm, i686"
TERMUX_PKG_SKIP_SRC_EXTRACT=true
TERMUX_PKG_AUTO_UPDATE=true
TERMUX_PKG_NO_STATICSPLIT=true
TERMUX_PKG_NO_DEVELSPLIT=true
# SHA256 of dartsdk-linux-<arch>-release.zip, also read by the flutter package.
_DART_SHA256_X86_64="182f6749b1e8c5e3dd7befbed531e0ef99b63f6880b4caba99f6719b503d5070"
_DART_SHA256_AARCH64="be4cb7cfdcd6902e470ce964ade174194a6f5bbdff6eab4fc3fe163343088e40"

termux_pkg_auto_update() {
	local base="https://storage.googleapis.com/dart-archive/channels/stable/release"
	local version sha_x64 sha_arm64

	version="$(curl --fail --location --silent --show-error "${base}/latest/VERSION" | jq --raw-output .version)"
	[[ -n "${version}" && "${version}" != "null" ]] || termux_error_exit "Failed to get latest version."

	if [[ "${version}" == "${TERMUX_PKG_VERSION}" ]]; then
		echo "INFO: No update needed. Already at version '${TERMUX_PKG_VERSION}'."
		return
	fi

	# Each .sha256sum file holds "<hash>  <file name>".
	sha_x64="$(curl --fail --location --silent "${base}/${version}/sdk/dartsdk-linux-x64-release.zip.sha256sum" | cut -d' ' -f1)"
	sha_arm64="$(curl --fail --location --silent "${base}/${version}/sdk/dartsdk-linux-arm64-release.zip.sha256sum" | cut -d' ' -f1)"
	if [[ ! "${sha_x64}" =~ ^[0-9a-f]{64}$ || ! "${sha_arm64}" =~ ^[0-9a-f]{64}$ ]]; then
		termux_error_exit "Failed to get checksums for dart ${version}."
	fi

	if [[ "${BUILD_PACKAGES}" == "false" ]]; then
		echo "INFO: package needs to be updated to ${version}."
		return
	fi

	sed \
		-e "s/^\(_DART_SHA256_X86_64=\).*/\1\"${sha_x64}\"/" \
		-e "s/^\(_DART_SHA256_AARCH64=\).*/\1\"${sha_arm64}\"/" \
		-i "${TERMUX_PKG_BUILDER_DIR}/build.sh"

	termux_pkg_upgrade_version "${version}"
}

termux_step_get_source() {
	local arch sha256
	case "${TERMUX_ARCH}" in
		aarch64) arch=arm64 sha256="${_DART_SHA256_AARCH64}" ;;
		x86_64) arch=x64 sha256="${_DART_SHA256_X86_64}" ;;
		*) termux_error_exit "Unsupported arch '${TERMUX_ARCH}'" ;;
	esac

	local zip="${TERMUX_PKG_CACHEDIR}/dartsdk-${TERMUX_PKG_VERSION}-linux-${arch}.zip"
	termux_download \
		"https://storage.googleapis.com/dart-archive/channels/stable/release/${TERMUX_PKG_VERSION}/sdk/dartsdk-linux-${arch}-release.zip" \
		"${zip}" \
		"${sha256}"

	rm -rf "${TERMUX_PKG_SRCDIR}"
	mkdir -p "${TERMUX_PKG_SRCDIR}"
	unzip -q -d "${TERMUX_PKG_SRCDIR}" "${zip}"
}

termux_step_make_install() {
	local ld_so
	case "${TERMUX_ARCH}" in
		aarch64) ld_so="ld-linux-aarch64.so.1" ;;
		x86_64) ld_so="ld-linux-x86-64.so.2" ;;
	esac

	rm -rf "${TERMUX_PREFIX}/lib/dart-sdk"
	mkdir -p "${TERMUX_PREFIX}/lib" "${TERMUX_PREFIX}/bin"
	cp -a "${TERMUX_PKG_SRCDIR}/dart-sdk" "${TERMUX_PREFIX}/lib/dart-sdk"

	# The upstream binaries point at /lib/ld-linux-*, which does not exist here.
	local file
	while IFS= read -r -d '' file; do
		if patchelf --print-interpreter "${file}" > /dev/null 2>&1; then
			patchelf --set-interpreter "${TERMUX_PREFIX}/lib/${ld_so}" "${file}"
		fi
	done < <(find "${TERMUX_PREFIX}/lib/dart-sdk/bin" -type f -perm -u+x -print0)

	for file in "${TERMUX_PREFIX}/lib/dart-sdk/bin/"*; do
		if [[ -f "${file}" && -x "${file}" ]]; then
			ln -sf "../lib/dart-sdk/bin/$(basename "${file}")" "${TERMUX_PREFIX}/bin/$(basename "${file}")"
		fi
	done

	install -Dm600 "${TERMUX_PKG_BUILDER_DIR}/dart-pub-bin.sh" \
		"${TERMUX_PREFIX}/etc/profile.d/dart-pub-bin.sh"
}
