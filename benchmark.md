# Benchmarks

hyperfine -r 12 --metrics all "./zig-out/bin/terminal_engine" --command-name base

Benchmark 1: base (12 runs)
                         mean ±      σ    min …    max
  Wall Time [ms]        184.8 ±   48.3  130.1 …  233.3
  CPU time [ms]         180.0 ±   44.3  129.5 …  217.7
  User time [ms]        167.9 ±   42.1  117.1 …  205.1
  System time [ms]       12.1 ±    3.5    7.0 …   17.7
  Memory [MiB]           67.1 ±    0.7   65.6 …   68.1
  CPU cycles [M]        110.7 ±  136.9    0.0 …  266.1
  Instructions [M]      346.5 ±  428.2    0.0 …  831.5
  Cache references [k]  585.9 ±  724.1    0.0 … 1415.6
  Cache misses [k]      111.5 ±  138.0    0.0 …  286.8
  Branch misses [k]     814.1 ± 1006.0    0.0 … 1955.4

Benchmark 2: clip_cull (12 runs)
                       mean     ±       σ          min     …     max
  Wall Time           206.1 ms  ±    30.0 ms     146.0 ms  …   241.6 ms
  CPU time            192.8 ms  ±    36.2 ms     133.6 ms  …   218.3 ms
  User time           178.6 ms  ±    34.1 ms     121.6 ms  …   205.8 ms
  System time          14.2 ms  ±     3.2 ms       7.2 ms  …    18.6 ms
  Memory               70.8 MiB ±     1.5 MiB     68.8 MiB …    73.9 MiB
  CPU cycles           79.0 M   ±   118.6 M        0.0 M   …   273.8 M
  Instructions        242.0 M   ±   362.7 M        0.0 M   …   830.1 M
  Cache references    436.7 k   ±   657.6 k        0.0 k   …  1494.1 k
  Cache misses        145.8 k   ±   228.5 k        0.0 k   …   625.8 k
  Branch misses       574.9 k   ±   865.3 k        0.0 k   …  2002.6 k

Benchmark 3: fast_proj_1 (12 runs)
                       mean     ±       σ          min     …     max
  Wall Time           191.2 ms  ±    50.5 ms     146.1 ms  …   265.9 ms
  CPU time            183.3 ms  ±    46.1 ms     145.4 ms  …   245.1 ms
  User time           154.4 ms  ±    39.3 ms     119.9 ms  …   209.7 ms
  System time          28.9 ms  ±     7.9 ms      20.8 ms  …    44.7 ms
  Memory               58.2 MiB ±     1.8 MiB     56.2 MiB …    62.0 MiB
  CPU cycles          173.7 M   ±   134.6 M        0.0 M   …   279.4 M
  Instructions        515.7 M   ±   401.7 M        0.0 M   …   830.1 M
  Cache references    590.5 k   ±   438.2 k        0.0 k   …   985.1 k
  Cache misses        356.8 k   ±   270.2 k        0.0 k   …   629.5 k
  Branch misses         1.2 M   ±     0.9 M        0.0 M   …     2.0 M

Benchmark 4
                       mean     ±       σ          min     …     max
  Wall Time            68.9 ms  ±     1.7 ms      67.4 ms  …    72.6 ms
  CPU time             68.6 ms  ±     1.7 ms      67.0 ms  …    72.3 ms
  User time            62.0 ms  ±     2.6 ms      58.3 ms  …    67.4 ms
  System time           6.6 ms  ±     1.5 ms       4.6 ms  …     9.0 ms
  Memory               72.3 MiB ±     1.9 MiB     70.7 MiB …    77.7 MiB
  CPU cycles          193.7 M   ±    16.8 M      147.2 M   …   204.3 M
  Instructions        574.2 M   ±    55.6 M      422.0 M   …   610.7 M
  Cache references      1.4 M   ±     0.0 M        1.4 M   …     1.4 M
  Cache misses        290.1 k   ±    54.6 k      181.4 k   …   380.3 k
  Branch misses         1.3 M   ±     0.1 M        1.0 M   …     1.4 M
