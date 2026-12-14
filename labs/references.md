# References

Reading list for the labs: courses, documentation and books, grouped by topic, and the tools to find answers yourself. Labs and planned labs link here instead of keeping their own lists.

---

## General: embedded Linux, Yocto, boot, Device Tree

* **Bootlin** (free slides and labs, BeaglePlay variants with the AM62x, a close relative of the AM67A):
  * *Embedded Linux system development*: toolchain, U-Boot, kernel and rootfs by hand (stages 1–2). <https://bootlin.com/training/embedded-linux/>
  * *Yocto Project and OpenEmbedded development*: the base of Labs 1–9 (stages 3–4). <https://bootlin.com/training/yocto/>
  * *Understanding Linux real-time with PREEMPT_RT*: the base of the RT series (STM32MP157 labs, adapted to our board). <https://bootlin.com/training/preempt-rt/>
  * Thomas Petazzoni, *Device Tree for Dummies* (ELC talk, stage 2).
* **Root Commit** free OpenEmbedded/Yocto training materials on BeaglePlay.
* **Yocto Project documentation** (scarthgap 5.0): *Overview and Concepts Manual* (build pipeline, sstate), *Reference Manual*, especially the *Variables Glossary*, *Tasks* and *Classes* chapters, and the *BitBake User Manual* (operators and overrides). <https://docs.yoctoproject.org/5.0/>
* **U-Boot documentation:** *Standard Boot* (bootstd), *Generic Distro Configuration* (extlinux), *Device Tree overlays*, *TI K3 boards*. <https://docs.u-boot.org/>
* **Linux kernel documentation:** `Documentation/devicetree/usage-model.rst`, `overlay-notes.rst`. The Devicetree specification: <https://www.devicetree.org/specifications/>
* **TI:** Processor SDK Linux for AM67 (*Foundational Components*), the J722S TRM (SPRUJB3, boot ROM chapter).
* **BeagleBoard.org:** BeagleY-AI documentation at <https://docs.beagleboard.org/>.
* **Books:** *Mastering Embedded Linux Programming* (F. Vasquez, C. Simmonds), *Embedded Linux Development Using Yocto Project* (O. Salvador, D. Angolini).

---

## Real-time Linux (PREEMPT_RT)

For the "Series: Real-time Linux with PREEMPT_RT" in `planned_labs.md`. Ranked by usefulness for an in-depth understanding (checked 2026-12-14).

1. **Linux kernel documentation, *Real-time preemption*** (`Documentation/core-api/real-time/`: theory, how realtime kernels differ, architecture porting) and ***Lock types and their rules*** (`Documentation/locking/locktypes.rst`). Written by the RT maintainers and up to date with the current kernel: what exactly changes in locks, softirqs, hrtimers and memory allocation. Start here.
   <https://docs.kernel.org/core-api/real-time/differences.html>, <https://docs.kernel.org/locking/locktypes.html>
2. **Bootlin, *Understanding Linux real-time with PREEMPT_RT*** (CC BY-SA 3.0): slides (131 pages) and labs. The closest thing to a book on the topic: theory, configuration, isolation, tracing, practice on an Arm board.
   <https://bootlin.com/doc/training/preempt-rt/preempt-rt-slides.pdf>, <https://bootlin.com/doc/training/preempt-rt/preempt-rt-stm32mp1-labs.pdf>
3. **John Ogness, *A Checklist for Writing Linux Real-Time Applications*** (ELCE 2020). What the application must do itself: why an RT kernel alone does not make user space real-time.
   Slides: <https://ogness.net/ese2020/ese2020_johnogness_rtchecklist.pdf>, video: <https://www.youtube.com/watch?v=NrjXEaTSyrw>, LWN write-up: <https://lwn.net/Articles/837472>, Linutronix blog: <https://www.linutronix.de/blog/A-Checklist-for-Real-Time-Applications-in-Linux>
4. **D. Bristot de Oliveira et al., *Demystifying the Real-Time Linux Scheduling Latency*** (ECRTS 2020). A formal model of what the PREEMPT_RT scheduling latency is made of, and why `cyclictest` is only a black box. The deepest item on the list. Read it together with the `rtla` and `timerlat` documentation, the tools that came out of the same work.
   <https://drops.dagstuhl.de/entities/document/10.4230/LIPIcs.ECRTS.2020.9>, <https://bristot.me/demystifying-the-real-time-linux-latency/>, <https://docs.kernel.org/tools/rtla/index.html>, <https://docs.kernel.org/trace/timerlat-tracer.html>
5. **Steven Rostedt, *Understanding PREEMPT_RT*** (talks at ELC, Kernel Recipes, a Linux Foundation webinar; several versions on YouTube). `rt_mutex`, priority-inheritance chains, threaded interrupts and softirqs, explained by one of the authors of the patch. Goes well alongside item 1.
6. **Paul McKenney, *Is Parallel Programming Hard, And, If So, What Can You Do About It?***, chapter "Parallel Real-Time Computing". What real time means from a kernel developer's point of view, the limits of real-time Linux, RTOS vs real-time Linux. Free.
   <https://www.kernel.org/pub/linux/kernel/people/paulmck/perfbook/perfbook.html>
7. **LWN realtime index.** The history of the project by year; Paul McKenney, *A realtime preemption overview* (2005) is outdated in details but explains the original idea well.
   <https://lwn.net/Kernel/Index/#Realtime>, <https://lwn.net/Articles/146861>
8. **Real-time Linux project wiki** (Linux Foundation): HOWTO "build a basic cyclic application", technical details, the patch version table. Outdated in places; the application HOWTO is still good.
   <https://wiki.linuxfoundation.org/realtime/documentation/start>, <https://wiki.linuxfoundation.org/realtime/preempt_rt_versions>
9. **Scheduler documentation:** `SCHED_DEADLINE` and RT group scheduling / throttling.
   <https://docs.kernel.org/scheduler/sched-deadline.html>, <https://docs.kernel.org/scheduler/sched-rt-group.html>
10. **Giorgio Buttazzo, *Hard Real-Time Computing Systems*** (Springer). Not about Linux: scheduling theory (rate monotonic, EDF, blocking analysis), the math behind `SCHED_FIFO` and `SCHED_DEADLINE`.

Also: the **TI Processor SDK Linux** documentation for the AM67A should have `cyclictest` numbers for TI's RT kernel, useful as a reference for our measurements.

### Instruments

* **Rigol DS1000Z series** (our DS1054Z), for "RT 6: Real time on the oscilloscope": *User Guide* (measurements and statistics, pulse width trigger, persistence, waveform record, pass/fail) and the *Programming Manual* (SCPI, `:MEASure:STATistic`).
  <https://www.rigol.com/dam/global/downloads/brochures/en/user-manual/oscillosopes/DS1000Z_UserGuide_EN.pdf>, <https://www.manualslib.com/manual/1596486/Rigol-Ds1000z-Series.html>

---

### Finding answers yourself
---

| Question | Tool |
|---|---|
| Where does the value of a variable come from? | `bitbake -e <recipe> \| less`, search `^# \$VAR` for the assignment history |
| Which package installs a file? | `oe-pkgdata-util find-path <path>`, `oe-pkgdata-util list-pkg-files <pkg>` |
| Which tasks does a recipe have, in which order? | `bitbake -c listtasks <recipe>`, `bitbake -g <image>` |
| What changed in the image? | `INHERIT += "buildhistory"`, `buildhistory-diff` |
| Who overrides a recipe? | `bitbake-layers show-appends`, `bitbake-layers show-overlayed` |
| How do others do it? | `grep -rn VAR poky/meta/classes-recipe meta-ti/` |
| What does U-Boot do? | `bootflow scan -lae`, `printenv`, `help <cmd>`, then the sources in `build/tmp/work/.../u-boot-*/git/` |
| What did the kernel get? | `/proc/device-tree`, `dtc -I dtb -O dts <file>.dtb` |
