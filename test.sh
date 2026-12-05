#!/bin/sh
set -e

# Compile and run the BookStride test suite
mkdir -p /tmp/clang-cache

swiftc -module-cache-path /tmp/clang-cache \
  BookStride/Models/ModelEnums.swift \
  BookStride/Utilities/StudioTheme.swift \
  BookStride/Utilities/DateUtilities.swift \
  BookStride/Utilities/Formatters.swift \
  BookStride/Models/SchemaExport.swift \
  BookStride/Services/WidgetSharedModels.swift \
  BookStride/Services/ReadingTimerService.swift \
  BookStride/Services/StreakCalculationService.swift \
  BookStride/Services/ReadingStatisticsService.swift \
  BookStride/Services/ReadingForecastService.swift \
  BookStride/Services/ReadingWrappedService.swift \
  BookStride/Services/DataExportService.swift \
  BookStride/Services/SharedBackupFolderService.swift \
  BookStride/Services/CoverImageOptimizer.swift \
  BookStride/Services/AppleBooksService.swift \
  BookStride/Services/BookImportService.swift \
  BookStride/Services/BookFileBookmarkService.swift \
  BookStride/Services/ReaderPreferences.swift \
  BookStride/Services/PDFScanImageProcessor.swift \
  BookStride/Services/BookMindService.swift \
  BookStride/Services/ReadingActivityAttributes.swift \
  BookStride/Services/ReadingLiveActivityManager.swift \
  BookStride/Services/BookStrideEntities.swift \
  BookStride/Services/IncomingShareQueue.swift \
  BookStride/Services/QuoteScannerService.swift \
  BookStride/Views/Journal/AestheticQuoteCardView.swift \
  BookStrideTests/ReadingTimerServiceTests.swift \
  BookStrideTests/StreakCalculationServiceTests.swift \
  BookStrideTests/ReadingStatisticsServiceTests.swift \
  BookStrideTests/DataExportServiceTests.swift \
  BookStrideTests/ValidationTests.swift \
  BookStrideTests/Phase2FeatureTests.swift \
  BookStrideTests/PolishReleaseTests.swift \
  BookStrideTests/ReadingWrappedServiceTests.swift \
  BookStrideTests/WidgetTimerServiceTests.swift \
  BookStrideTests/AppleBooksAndImportTests.swift \
  BookStrideTests/AppleEcosystemIntegrationTests.swift \
  BookStrideTests/QuoteScannerTests.swift \
  BookStrideTests/QuoteCardTests.swift \
  BookStrideTests/DeskAndStorageEnhancementsTests.swift \
  BookStrideTests/StudioThemeTests.swift \
  BookStrideTests/SharedBackupFolderTests.swift \
  BookStrideTests/BookReaderAndBookmarkTests.swift \
  BookStrideTests/TestRunner.swift \
  -o /tmp/BookStride_runner

/tmp/BookStride_runner

