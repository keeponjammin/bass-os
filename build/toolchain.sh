# Sourced in the kernel and U-Boot containers: the compiler dArkOS builds both
# with, Linaro GCC 6.3.1.
checkout() {
	git init -q "$3"
	git -C "$3" fetch -q --depth 1 "$1" "$2"
	git -C "$3" checkout -q FETCH_HEAD
}
checkout https://github.com/rockchip-toybrick/gcc-linaro-6.3.1-2017.05-x86_64_aarch64-linux-gnu.git \
	46d00ad5a58edae59b2bc16f4694510b93d51889 /opt/toolchain
export PATH="/opt/toolchain/bin:$PATH" CROSS_COMPILE=aarch64-linux-gnu- KCFLAGS=-w
