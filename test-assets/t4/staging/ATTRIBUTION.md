# T4-HLG10-EBU-01

- Source page: https://dvb.org/specifications/verification-validation/hevc-test-content/
- Source download URL: https://fetch.dvb.org/?filename=DVB_7680x4320_HEVC_50fps_HLG10.ts
- Rights holder and license: EBU; Creative Commons Attribution 4.0 International (CC BY 4.0): https://creativecommons.org/licenses/by/4.0/
- Attribution from the DVB source page: original sequences recorded by Frans de Jong (EBU) in June 2019; published by DVB.
- Attribution to retain: “HLG test sequence by EBU (original recording: Frans de Jong), published by DVB; CC BY 4.0.” Source and license links are listed above.
- Download/registration date: 2026-09-14.
- Sample size: 63,111,224 bytes.
- SHA-256: `B9EA646565751BB41CFC1F954172FDF5162C890D35AAC22238F536F6CF425300`.
- Integrity check: transport-stream sync byte `0x47` observed at offsets 0, 188, and 376; file size is divisible by 188. This does not establish codec, profile, bit depth, or color metadata.
- No modification or transcode was performed. Keep this file in test staging; do not package it as an application asset.

# T4-PQ10-EBU-01

- Source page: https://dvb.org/specifications/verification-validation/hevc-test-content/
- Source download URL: https://fetch.dvb.org/?filename=DVB_7680x4320_HEVC_50fps_PQ10.ts
- Rights holder and license: EBU; Creative Commons Attribution 4.0 International (CC BY 4.0): https://creativecommons.org/licenses/by/4.0/
- Source-page description: DVB labels this download as an 8K HEVC HDR transport stream using PQ transfer characteristics; the page identifies the EBU as copyright holder and licensor.
- Attribution to retain: “PQ10 test sequence recorded by Frans de Jong (EBU), converted from HLG to PQ10 by Andrew Cotton (BBC) using a BBC LUT in Blackmagic Resolve, and published by DVB; CC BY 4.0.”
- Download/registration date: 2026-09-14.
- Sample size: 37,517,844 bytes.
- SHA-256: `33773E7275B83976B0D9A19D3AED47AA0FEDB1280BA2019FE3DD344A05DA8D83`.
- Integrity check: file size is divisible by 188; sync byte `0x47` matched all 199,563 packet-start offsets. This basic transport-stream check does not verify codec/profile, bit depth, HDR10 static metadata, or playback/output capability.
- No modification or transcode was performed. Keep this file in test staging; do not package it as an application asset.
