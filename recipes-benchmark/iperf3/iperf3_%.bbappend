# glibc dlopen()s libgcc_s.so.1 for pthread_cancel(), which iperf3 uses to stop
# its stream threads; a dlopen() dependency is not detected from DT_NEEDED
RDEPENDS:${PN} += "libgcc"