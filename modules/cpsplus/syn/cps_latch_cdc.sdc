# CPS+ 2.0, CPS-1: cps_latch_cdc hands the latch byte from 96 MHz to 48 MHz.
# q holds for at least two 48 MHz periods (41.7 ns) before dout samples it,
# so the bus only needs to arrive within one period, and it has no hold
# requirement. The tog and ack synchronizers keep their normal timing.
set_max_delay -from [get_keepers {*|cps_latch_cdc:*|q[*]}] -to [get_keepers {*|cps_latch_cdc:*|dout[*]}] 20.000
set_min_delay -from [get_keepers {*|cps_latch_cdc:*|q[*]}] -to [get_keepers {*|cps_latch_cdc:*|dout[*]}] -20.000
