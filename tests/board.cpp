#include <algorithm>
#include <chrono>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <format>
#include <fstream>
#include <regex>
#include <sstream>
#include <string>
#include <vector>

#include <unistd.h>

#include <sys/klog.h>
#include <sys/mman.h>

namespace fs = std::filesystem;
using namespace std::chrono_literals;
using Clock = std::chrono::steady_clock;

namespace {

bool failed = false;

bool check(const char *name, bool passed, const std::string &detail) {
  std::puts(std::format("{} {}: {}", passed ? "ok  " : "FAIL", name, detail).c_str());
  failed |= !passed;
  return passed;
}

std::string read(const fs::path &path) {
  std::ifstream file(path, std::ios::binary);
  return {std::istreambuf_iterator<char>(file), {}};
}

std::string kernel_log() {
  std::string log(std::max(klogctl(10, nullptr, 0), 0), '\0');
  log.resize(std::max(klogctl(3, log.data(), static_cast<int>(log.size())), 0));
  return log;
}

struct Range {
  std::uint64_t start, end; // inclusive
};

// the audio driver logs its pool whether it uses the region or skips it
std::vector<Range> audio_pools(const std::string &log) {
  const std::regex line(
      "cix-ipbloq-hda .*RSVL: (?:reserved ([0-9]+)MB DMA at 0x([0-9a-f]+)|ignoring DMA region 0x([0-9a-f]+)\\+0x([0-9a-f]+))");
  std::vector<Range> pools;
  for (std::sregex_iterator match(log.begin(), log.end(), line), none; match != none; ++match) {
    const bool used = (*match)[1].matched;
    const std::uint64_t start = std::stoull((*match)[used ? 2 : 3], nullptr, 16);
    const std::uint64_t size = used ? std::stoull((*match)[1]) << 20 : std::stoull((*match)[4], nullptr, 16);
    pools.push_back({start, start + size - 1});
  }
  return pools;
}

void check_pool(const std::vector<Range> &pools) {
  std::istringstream iomem(read("/proc/iomem"));
  const std::regex ram("^([0-9a-f]+)-([0-9a-f]+) : System RAM$");
  bool seen = false, overlap = false;
  std::smatch match;
  for (std::string line; std::getline(iomem, line);) {
    if (!std::regex_match(line, match, ram)) continue;
    const Range range{std::stoull(match[1], nullptr, 16), std::stoull(match[2], nullptr, 16)};
    seen |= range.end != 0;
    overlap |= std::ranges::any_of(pools, [&](const Range &pool) { return pool.start <= range.end && range.start <= pool.end; });
  }
  check("dma-pool", seen && !pools.empty() && !overlap,
        !seen           ? "cannot read /proc/iomem"
        : pools.empty() ? "the audio driver logged no pool"
        : overlap       ? std::format("audio pool at {:#x} is ordinary RAM", pools[0].start)
                        : std::format("audio pool at {:#x} is reserved", pools[0].start));
}

std::vector<fs::path> codec_files() {
  std::vector<fs::path> codecs;
  std::error_code error;
  for (const auto &device : fs::directory_iterator("/sys/bus/platform/drivers/cix-ipbloq-hda", error))
    for (const auto &card : fs::directory_iterator(device.path() / "sound", error)) {
      const fs::path proc = "/proc/asound/" + card.path().filename().string();
      for (const auto &entry : fs::directory_iterator(proc, error))
        if (entry.path().filename().string().starts_with("codec#")) codecs.push_back(entry.path());
    }
  return codecs;
}

// reading a codec file sends verbs, which makes the controller write its responses to memory
bool drive(const std::vector<fs::path> &codecs, Clock::duration duration) {
  bool answered = !codecs.empty();
  for (const auto end = Clock::now() + duration; answered && Clock::now() < end; usleep(10000))
    for (const auto &codec : codecs) {
      const std::string text = read(codec);
      answered &= !text.empty() && text.find("Pin-ctls: 0xffffffff") == std::string::npos;
    }
  return answered;
}

std::size_t available_bytes() {
  std::istringstream meminfo(read("/proc/meminfo"));
  for (std::string word; meminfo >> word;)
    if (std::size_t kib = 0; word == "MemAvailable:" && meminfo >> kib) return kib << 10;
  return 0;
}

// holds nearly all free memory while the audio controller is busy, so a stray write lands in it
void check_memory(const std::vector<fs::path> &codecs) {
  constexpr std::size_t headroom = std::size_t{1} << 30;
  std::ofstream("/proc/self/oom_score_adj") << 1000;
  const auto end = Clock::now() + 8min;
  int cycle = 0;
  bool answered = true;
  while (answered && Clock::now() < end) {
    cycle++;
    std::ofstream("/proc/sys/vm/drop_caches") << 3;
    std::ofstream("/proc/sys/vm/compact_memory") << 1;
    const std::size_t available = available_bytes(), bytes = available > headroom ? available - headroom : 0;
    void *memory = bytes ? mmap(nullptr, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0) : MAP_FAILED;
    if (memory == MAP_FAILED || mlock(memory, bytes)) {
      check("memory", false, std::format("cannot lock {} MiB", bytes >> 20));
      return;
    }
    auto *words = static_cast<std::uint64_t *>(memory);
    const std::size_t count = bytes / sizeof *words;
    const auto pattern = [&](std::size_t i) { return (i + 1) * 0x9e3779b97f4a7c15ULL ^ cycle; };
    for (std::size_t i = 0; i < count; i++)
      words[i] = pattern(i);
    answered = drive(codecs, 3s);
    std::size_t changed = 0;
    for (std::size_t i = 0; i < count; i++)
      changed += static_cast<volatile std::uint64_t *>(words)[i] != pattern(i);
    munmap(memory, bytes);
    if (changed) {
      check("memory", false, std::format("cycle {}: {} held words changed", cycle, changed));
      return;
    }
    answered &= drive(codecs, 2s);
  }
  check("memory", answered, answered ? std::format("no change in {} cycles with audio busy", cycle) : "the codec stopped answering");
}

void check_kernel_log() {
  const std::regex bad("pagealloc: |BUG:|Oops|WARNING:|cix-rsvl: cannot reserve");
  std::istringstream log(kernel_log());
  std::string first;
  int lines = 0, matches = 0;
  for (std::string line; std::getline(log, line); lines++)
    if (std::regex_search(line, bad) && !matches++) first = line;
  check("kernel-log", lines && !matches,
        !lines    ? "cannot read it"
        : matches ? std::format("{} errors, first: {}", matches, first)
                  : "no errors");
}

} // namespace

int main() {
  std::setvbuf(stdout, nullptr, _IOLBF, 0);
  std::error_code error;
  const bool sky1 = std::ranges::any_of(fs::directory_iterator("/sys/bus/acpi/devices", error), [](const fs::directory_entry &device) {
    return device.path().filename().string().starts_with("CIXH");
  });
  if (!sky1 || geteuid()) {
    std::puts("FAIL setup: run as root on a CIX Sky1 machine booted with ACPI");
    return 1;
  }
  std::signal(SIGALRM, [](int) {
    constexpr char message[] = "FAIL deadline: a check hung or ran too long\n";
    [[maybe_unused]] const auto written = write(STDOUT_FILENO, message, sizeof message - 1);
    _exit(1);
  });
  alarm(590);

  check_pool(audio_pools(kernel_log()));
  const auto codecs = codec_files();
  // the stray writes need a working driver
  if (check("audio", drive(codecs, 100ms), codecs.empty() ? "no codec on the CIX audio driver" : "the codec answers")) check_memory(codecs);
  check_kernel_log();
  return failed;
}
