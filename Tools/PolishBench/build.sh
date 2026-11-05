#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p Tools/PolishBench/.build
swiftc -O -D POLISH_BENCH -swift-version 6 -parse-as-library -o Tools/PolishBench/.build/polish-bench \
  Tools/PolishBench/*.swift \
  EchoNode/Core/Enhancement/{FoundationModelsPolisher,PolishPromptBuilder,PolishSafetyCheck,PolishChunks,PolishBudget,CleanupIntensity,ToneStyle,EnhancementPipeline,EnhancementLanguage,TranscriptLanguageDetector,SelfCorrectionResolver,FillerWordRemover,EnterCommandDetector,PhraseReplacer,TextNormalizer,ListFormatter}.swift \
  Tools/ValidationHarness/Sources/HarnessCore/WER.swift
