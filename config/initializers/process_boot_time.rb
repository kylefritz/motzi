# When this process booted. SampleProcessMemoryJob stores it with each memory
# sample, so a change between samples marks a restart (deploy, crash or OOM kill).
Rails.application.config.x.process_booted_at = Time.current
