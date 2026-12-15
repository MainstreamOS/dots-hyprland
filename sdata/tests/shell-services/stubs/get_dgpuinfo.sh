#!/usr/bin/env bash
# Stands in for the dGPU router while the card sleeps: what get_nvidia_dgpu.sh reports then.
echo "dgpu" >> "$SVC_CTL/calls.log"
echo '{"vendor": "nvidia", "asleep": true, "name": "NVIDIA GeForce RTX 4060 Laptop GPU", "usagePercent": 0, "vramUsedGB": 0, "vramTotalGB": 8.0, "vramPercent": 0, "tempEdgeC": null, "tempJunctionC": null, "tempMemC": null, "fanRpm": null, "fanPercent": 0, "powerW": 0, "powerLimitW": 80.00}'
