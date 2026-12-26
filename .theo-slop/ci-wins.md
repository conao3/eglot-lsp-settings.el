# CI execution time

## One measured opportunity

In update-data.yml, move Install keg immediately before Run checks and give it the same changed-file condition. The diff uses Git and `make -n data` shows only two direct Emacs invocations. An unchanged run avoids one clone. Changed runs save zero clone seconds.

Five fresh temporary destinations in this VM took 0.714964, 0.568607, 0.877518, 0.634757 and 0.387506 seconds. Median avoidable execution time is 0.634757 seconds per unchanged run. This estimate excludes queue time and does not predict GitHub network latency. Python time.perf_counter measured only the following command at Keg commit 361ef1a182aaeb4bc92307870e31de0fa15ec9a0.

    git clone --depth 1 https://github.com/conao3/keg.el.git "$destination"

## Other checks

ci.yml runs separate 31.1 and snapshot checks plus 31.1 end-to-end tests. The two 31.1 jobs repeat dependency setup and compilation but run concurrently. Sharing artifacts would add a dependency between jobs. Neither workflow caches Keg or Vow. The Go installer in the end-to-end job may also benefit from caching. Savings are unmeasured.

CI has no PR concurrency group. Neither workflow specifies job timeouts. These affect superseded or stalled runs. There is no explicit Nix or Cargo build, single-job cap or source build of Keg in either workflow. Both use release tags for checkout and setup-emacs. No workflow or lock edits.
