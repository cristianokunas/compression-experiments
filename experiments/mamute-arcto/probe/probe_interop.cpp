// Probe de interop OMP-offload x HIP para a integracao ARCTO->mamute (passo 0).
//
// O mamute em AMD aloca device memory com omp_target_alloc e lanca kernels
// com is_device_ptr; o ARCTO e HIP. Este probe responde, no no real:
//   P1  ponteiro omp_target_alloc aceito pelas APIs HIP e pelo ARCTO
//       (round-trip LZ4 batched com entrada E saida em ponteiros OMP);
//   P2  ponteiro hipMalloc consumido por kernel omp target is_device_ptr;
//   P3  hipMemcpyAsync device->host pinado sobreposto a compute OMP
//       (o primitivo do staging assincrono que a banca pediu);
//   P4  o proprio link: amdclang++ -fopenmp --offload-arch + libarcto (hipcc).
//
// Compilar (no no, module rocm carregado):
//   amdclang++ -O2 -std=c++17 -fopenmp --offload-arch=gfx942 \
//     -D__HIP_PLATFORM_AMD__ probe_interop.cpp -o probe_interop \
//     -I$ARCTO/include -L$ARCTO_BUILD/lib -larcto \
//     -L$ROCM_PATH/lib -lamdhip64 -Wl,-rpath,$ARCTO_BUILD/lib

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

#include <omp.h>
#include <hip/hip_runtime.h>
#include <arcto/lz4.h>

#define HIPCHK(x)                                                                 \
  do {                                                                            \
    hipError_t e_ = (x);                                                          \
    if (e_ != hipSuccess) {                                                       \
      std::printf("FAIL %s:%d %s -> %s\n", __FILE__, __LINE__, #x,                \
                  hipGetErrorString(e_));                                         \
      std::exit(1);                                                               \
    }                                                                             \
  } while (0)

static int g_fail = 0;
static size_t g_pool_mb = 4096;   // P6 pool size; argv[1] overrides
static void verdict(const char *name, bool ok, const char *detail = "") {
  std::printf("%s %s %s\n", ok ? "PASS" : "FAIL", name, detail);
  if (!ok)
    g_fail = 1;
}

int main(int argc, char **argv) {
  if (argc > 1)
    g_pool_mb = std::strtoull(argv[1], nullptr, 10);
  const int omp_dev = omp_get_default_device();
  int hip_dev = -1;
  HIPCHK(hipGetDevice(&hip_dev));
  std::printf("omp default device=%d  hip current device=%d  omp num=%d\n", omp_dev, hip_dev,
              omp_get_num_devices());

  constexpr size_t N = 1 << 22;   // 4 Mi elementos double = 32 MB por buffer
  const size_t bytes = N * sizeof(double);

  // ---------------------------------------------------------------- P1
  {
    auto *in = static_cast<double *>(omp_target_alloc(bytes, omp_dev));
    auto *out = static_cast<double *>(omp_target_alloc(bytes, omp_dev));
    verdict("P1.alloc omp_target_alloc", in != nullptr && out != nullptr);

// preenche via kernel OMP (campo suave, comprime bem)
#pragma omp target teams distribute parallel for is_device_ptr(in) device(omp_dev)
    for (size_t i = 0; i < N; ++i)
      in[i] = 1.0 + 0.25 * double(i % 1024);

    // P1a: a runtime HIP aceita o ponteiro OMP num memcpy D2H?
    std::vector<double> host(N);
    hipError_t e = hipMemcpy(host.data(), in, bytes, hipMemcpyDeviceToHost);
    verdict("P1a hipMemcpy D2H de ponteiro omp_target_alloc",
            e == hipSuccess && host[1] == 1.25, hipGetErrorString(e));

    // P1b/P1c: round-trip LZ4 do ARCTO com entrada e saida em ponteiros OMP.
    const size_t chunk = 1 << 16;
    const size_t nchunks = bytes / chunk;
    size_t temp_bytes = 0, max_out = 0;
    arctoStatus_t s1 = arctoBatchedLZ4CompressGetTempSize(nchunks, chunk, arctoBatchedLZ4DefaultOpts,
                                                          &temp_bytes);
    arctoStatus_t s2 = arctoBatchedLZ4CompressGetMaxOutputChunkSize(
        chunk, arctoBatchedLZ4DefaultOpts, &max_out);
    verdict("P1b arcto GetTempSize/MaxOutput", s1 == arctoSuccess && s2 == arctoSuccess);

    void *temp = nullptr, *comp_pool = nullptr;
    HIPCHK(hipMalloc(&temp, temp_bytes));
    HIPCHK(hipMalloc(&comp_pool, nchunks * max_out));
    std::vector<const void *> h_in_ptrs(nchunks);
    std::vector<void *> h_out_ptrs(nchunks);
    std::vector<size_t> h_in_sz(nchunks, chunk);
    for (size_t c = 0; c < nchunks; ++c) {
      h_in_ptrs[c] = reinterpret_cast<const char *>(in) + c * chunk;
      h_out_ptrs[c] = static_cast<char *>(comp_pool) + c * max_out;
    }
    const void **d_in_ptrs;
    void **d_out_ptrs;
    size_t *d_in_sz, *d_out_sz;
    HIPCHK(hipMalloc(&d_in_ptrs, nchunks * sizeof(void *)));
    HIPCHK(hipMalloc(&d_out_ptrs, nchunks * sizeof(void *)));
    HIPCHK(hipMalloc(&d_in_sz, nchunks * sizeof(size_t)));
    HIPCHK(hipMalloc(&d_out_sz, nchunks * sizeof(size_t)));
    HIPCHK(hipMemcpy(d_in_ptrs, h_in_ptrs.data(), nchunks * sizeof(void *),
                     hipMemcpyHostToDevice));
    HIPCHK(hipMemcpy(d_out_ptrs, h_out_ptrs.data(), nchunks * sizeof(void *),
                     hipMemcpyHostToDevice));
    HIPCHK(hipMemcpy(d_in_sz, h_in_sz.data(), nchunks * sizeof(size_t), hipMemcpyHostToDevice));

    // first call pays the code-object load; the timed one is the second
    arctoStatus_t sc =
        arctoBatchedLZ4CompressAsync(d_in_ptrs, d_in_sz, chunk, nchunks, temp, temp_bytes,
                                     d_out_ptrs, d_out_sz, arctoBatchedLZ4DefaultOpts, 0);
    HIPCHK(hipDeviceSynchronize());
    auto tc0 = std::chrono::steady_clock::now();
    sc = arctoBatchedLZ4CompressAsync(d_in_ptrs, d_in_sz, chunk, nchunks, temp, temp_bytes,
                                      d_out_ptrs, d_out_sz, arctoBatchedLZ4DefaultOpts, 0);
    HIPCHK(hipDeviceSynchronize());
    const double ms_comp =
        std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - tc0).count();
    std::vector<size_t> h_out_sz(nchunks);
    HIPCHK(hipMemcpy(h_out_sz.data(), d_out_sz, nchunks * sizeof(size_t),
                     hipMemcpyDeviceToHost));
    size_t comp_total = 0;
    for (auto v : h_out_sz)
      comp_total += v;
    verdict("P1c arcto LZ4 compress de entrada omp_target_alloc",
            sc == arctoSuccess && comp_total > 0 && comp_total < bytes);
    std::printf("     razao lossless no campo sintetico: %.2fx (%zu -> %zu)\n",
                double(bytes) / double(comp_total), bytes, comp_total);
    std::printf("     compress %zu chunks de %zu KB: %.2f ms (%.2f GB/s)\n", nchunks, chunk / 1024,
                ms_comp, double(bytes) / ms_comp / 1e6);

    // decompress de volta para OUTRO ponteiro omp_target_alloc
    std::vector<void *> h_dec_ptrs(nchunks);
    for (size_t c = 0; c < nchunks; ++c)
      h_dec_ptrs[c] = reinterpret_cast<char *>(out) + c * chunk;
    void **d_dec_ptrs;
    size_t *d_dec_sz, *d_actual;
    arctoStatus_t *d_st;
    HIPCHK(hipMalloc(&d_dec_ptrs, nchunks * sizeof(void *)));
    HIPCHK(hipMalloc(&d_dec_sz, nchunks * sizeof(size_t)));
    HIPCHK(hipMalloc(&d_actual, nchunks * sizeof(size_t)));
    HIPCHK(hipMalloc(&d_st, nchunks * sizeof(arctoStatus_t)));
    HIPCHK(hipMemcpy(d_dec_ptrs, h_dec_ptrs.data(), nchunks * sizeof(void *),
                     hipMemcpyHostToDevice));
    std::vector<size_t> h_dec_cap(nchunks, chunk);
    HIPCHK(hipMemcpy(d_dec_sz, h_dec_cap.data(), nchunks * sizeof(size_t),
                     hipMemcpyHostToDevice));
    size_t dtemp_bytes = 0;
    arctoBatchedLZ4DecompressGetTempSize(nchunks, chunk, &dtemp_bytes);
    void *dtemp = nullptr;
    HIPCHK(hipMalloc(&dtemp, dtemp_bytes));
    arctoStatus_t sd = arctoBatchedLZ4DecompressAsync(
        const_cast<const void *const *>(d_out_ptrs), d_out_sz, d_dec_sz, d_actual, nchunks, dtemp,
        dtemp_bytes, const_cast<void *const *>(d_dec_ptrs), d_st, 0);
    HIPCHK(hipDeviceSynchronize());
    auto td0 = std::chrono::steady_clock::now();
    sd = arctoBatchedLZ4DecompressAsync(
        const_cast<const void *const *>(d_out_ptrs), d_out_sz, d_dec_sz, d_actual, nchunks, dtemp,
        dtemp_bytes, const_cast<void *const *>(d_dec_ptrs), d_st, 0);
    HIPCHK(hipDeviceSynchronize());
    const double ms_dec =
        std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - td0).count();
    std::printf("     decompress: %.2f ms (%.2f GB/s)\n", ms_dec, double(bytes) / ms_dec / 1e6);
    std::vector<double> back(N);
    HIPCHK(hipMemcpy(back.data(), out, bytes, hipMemcpyDeviceToHost));
    verdict("P1d arcto LZ4 decompress para saida omp_target_alloc (bit-exato)",
            sd == arctoSuccess && std::memcmp(back.data(), host.data(), bytes) == 0);

    hipFree(temp); hipFree(comp_pool); hipFree(dtemp);
    hipFree((void *) d_in_ptrs); hipFree((void *) d_out_ptrs);
    hipFree(d_in_sz); hipFree(d_out_sz);
    hipFree((void *) d_dec_ptrs); hipFree(d_dec_sz); hipFree(d_actual); hipFree(d_st);
    omp_target_free(in, omp_dev);
    omp_target_free(out, omp_dev);
  }

  // ---------------------------------------------------------------- P2
  {
    double *p = nullptr;
    HIPCHK(hipMalloc(&p, bytes));
#pragma omp target teams distribute parallel for is_device_ptr(p) device(omp_dev)
    for (size_t i = 0; i < N; ++i)
      p[i] = 3.5 * double(i & 255);
    std::vector<double> host(N);
    HIPCHK(hipMemcpy(host.data(), p, bytes, hipMemcpyDeviceToHost));
    verdict("P2 kernel omp is_device_ptr sobre ponteiro hipMalloc",
            host[7] == 3.5 * 7 && host[300] == 3.5 * (300 & 255));
    hipFree(p);
  }

  // ---------------------------------------------------------------- P3
  {
    double *d_src = nullptr, *h_pin = nullptr, *d_work = nullptr;
    HIPCHK(hipMalloc(&d_src, bytes));
    HIPCHK(hipMalloc(&d_work, bytes));
    HIPCHK(hipHostMalloc(&h_pin, bytes));
    HIPCHK(hipMemset(d_src, 0x2a, bytes));
    hipStream_t stream;
    HIPCHK(hipStreamCreateWithFlags(&stream, hipStreamNonBlocking));

    auto omp_kernel = [&](int reps) {
      for (int r = 0; r < reps; ++r)
#pragma omp target teams distribute parallel for is_device_ptr(d_work) device(omp_dev)
        for (size_t i = 0; i < N; ++i)
          d_work[i] = d_work[i] * 0.999 + 1.0;
    };

    auto t0 = std::chrono::steady_clock::now();
    HIPCHK(hipMemcpyAsync(h_pin, d_src, bytes, hipMemcpyDeviceToHost, stream));
    HIPCHK(hipStreamSynchronize(stream));
    auto t_copy = std::chrono::steady_clock::now() - t0;

    t0 = std::chrono::steady_clock::now();
    omp_kernel(20);
    auto t_kern = std::chrono::steady_clock::now() - t0;

    t0 = std::chrono::steady_clock::now();
    HIPCHK(hipMemcpyAsync(h_pin, d_src, bytes, hipMemcpyDeviceToHost, stream));
    omp_kernel(20);
    HIPCHK(hipStreamSynchronize(stream));
    auto t_both = std::chrono::steady_clock::now() - t0;

    const double ms_copy = std::chrono::duration<double, std::milli>(t_copy).count();
    const double ms_kern = std::chrono::duration<double, std::milli>(t_kern).count();
    const double ms_both = std::chrono::duration<double, std::milli>(t_both).count();
    const bool data_ok = reinterpret_cast<unsigned char *>(h_pin)[123] == 0x2a;
    verdict("P3 hipMemcpyAsync pinado + compute OMP concorrentes", data_ok);
    std::printf("     copia=%.2fms kernel=%.2fms juntos=%.2fms (soma=%.2fms)\n", ms_copy, ms_kern,
                ms_both, ms_copy + ms_kern);

    hipStreamDestroy(stream);
    hipFree(d_src); hipFree(d_work); hipHostFree(h_pin);
  }

  // ---------------------------------------------------------------- P5
  // O take-out do store e um hipMemcpyAsync D2D cuja ORIGEM e um ponteiro omp_target_alloc.
  // Se a runtime HIP nao reconhece esse ponteiro como memoria de device, cai num caminho por
  // CPU (leitura da VRAM pelo BAR), invisivel na APU e catastrofico numa GPU discreta.
  {
    auto *d_omp = static_cast<double *>(omp_target_alloc(bytes, omp_dev));
    double *d_hip = nullptr, *d_dst = nullptr;
    HIPCHK(hipMalloc(&d_hip, bytes));
    HIPCHK(hipMalloc(&d_dst, bytes));
#pragma omp target teams distribute parallel for is_device_ptr(d_omp) device(omp_dev)
    for (size_t i = 0; i < N; ++i)
      d_omp[i] = double(i);
    HIPCHK(hipMemset(d_hip, 0, bytes));
    hipStream_t stream;
    HIPCHK(hipStreamCreateWithFlags(&stream, hipStreamNonBlocking));

    hipPointerAttribute_t attr{};
    hipError_t ea = hipPointerGetAttributes(&attr, d_omp);
    std::printf("     hipPointerGetAttributes(omp ptr): %s, type=%d (device=%d host=%d)\n",
                hipGetErrorString(ea), int(attr.type), int(hipMemoryTypeDevice),
                int(hipMemoryTypeHost));

    auto timed = [&](const char *what, auto fn) {
      fn();   // warm
      HIPCHK(hipStreamSynchronize(stream));
      auto t0 = std::chrono::steady_clock::now();
      for (int r = 0; r < 5; ++r) fn();
      HIPCHK(hipStreamSynchronize(stream));
      const double ms =
          std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count() / 5;
      std::printf("     %-44s %8.2f ms  (%.1f GB/s)\n", what, ms, double(bytes) / ms / 1e6);
      return ms;
    };
    const double ms_hip_hip = timed("D2D hipMalloc -> hipMalloc (memcpyAsync)", [&] {
      HIPCHK(hipMemcpyAsync(d_dst, d_hip, bytes, hipMemcpyDeviceToDevice, stream));
    });
    const double ms_omp_hip = timed("D2D omp_target_alloc -> hipMalloc (memcpyAsync)", [&] {
      HIPCHK(hipMemcpyAsync(d_dst, d_omp, bytes, hipMemcpyDeviceToDevice, stream));
    });
    timed("D2D omp_target_alloc -> hipMalloc (DtoDAsync)", [&] {
      HIPCHK(hipMemcpyDtoDAsync(reinterpret_cast<hipDeviceptr_t>(d_dst),
                                reinterpret_cast<hipDeviceptr_t>(d_omp), bytes, stream));
    });
    timed("D2H omp_target_alloc -> pinado (memcpyAsync)", [&] {
      static double *h_pin = nullptr;
      if (!h_pin) HIPCHK(hipHostMalloc(&h_pin, bytes));
      HIPCHK(hipMemcpyAsync(h_pin, d_omp, bytes, hipMemcpyDeviceToHost, stream));
    });
    timed("copia por kernel OMP is_device_ptr (sincrona)", [&] {
#pragma omp target teams distribute parallel for is_device_ptr(d_omp, d_dst) device(omp_dev)
      for (size_t i = 0; i < N; ++i)
        d_dst[i] = d_omp[i];
    });
    std::vector<double> chk(N);
    HIPCHK(hipMemcpy(chk.data(), d_dst, bytes, hipMemcpyDeviceToHost));
    verdict("P5 take-out D2D de ponteiro omp_target_alloc (dados ok)", chk[12345] == 12345.0);
    std::printf("     razao omp->hip / hip->hip = %.1fx%s\n", ms_omp_hip / ms_hip_hip,
                ms_omp_hip > 4 * ms_hip_hip ? "  <== caminho lento: ponteiro OMP nao e visto como device" : "");
    hipStreamDestroy(stream);
    hipFree(d_hip); hipFree(d_dst); omp_target_free(d_omp, omp_dev);
  }

  // ---------------------------------------------------------------- P6
  // O store escreve cada nivel numa regiao ainda nao tocada de um pool pinado de varios GB.
  // Mede D2H/H2D de fatias de 18 MB em regioes frias do pool, para memoria pinada coerente
  // (hipHostMallocDefault) e nao coerente, com o engine que a runtime escolher
  // (HSA_ENABLE_SDMA no ambiente decide SDMA vs blit).
  {
    const size_t slice = size_t(18) << 20;
    const size_t pool_bytes = size_t(g_pool_mb) << 20;
    const size_t nslices = std::max<size_t>(1, std::min<size_t>(40, pool_bytes / slice));
    double *d_buf = nullptr;
    HIPCHK(hipMalloc(&d_buf, slice));
    HIPCHK(hipMemset(d_buf, 0x5a, slice));
    hipStream_t stream;
    HIPCHK(hipStreamCreateWithFlags(&stream, hipStreamNonBlocking));
    const char *sdma = std::getenv("HSA_ENABLE_SDMA");
    std::printf("     pool pinado de %zu MB, %zu fatias de 18 MB, HSA_ENABLE_SDMA=%s\n",
                pool_bytes >> 20, nslices, sdma ? sdma : "(default)");
    struct Flavor { const char *name; unsigned flags; };
    const Flavor flavors[] = {{"coerente (Default)", hipHostMallocDefault},
                              {"nao coerente (NonCoherent)", hipHostMallocNonCoherent}};
    for (const Flavor &f : flavors) {
      char *pool = nullptr;
      hipError_t e = hipHostMalloc(reinterpret_cast<void **>(&pool), pool_bytes, f.flags);
      if (e != hipSuccess) {
        std::printf("     %-28s hipHostMalloc falhou: %s\n", f.name, hipGetErrorString(e));
        continue;
      }
      auto run = [&](const char *dir, bool d2h) {
        double total = 0, worst = 0;
        for (size_t s = 0; s < nslices; ++s) {
          char *h = pool + s * slice;
          auto t0 = std::chrono::steady_clock::now();
          if (d2h)
            HIPCHK(hipMemcpyAsync(h, d_buf, slice, hipMemcpyDeviceToHost, stream));
          else
            HIPCHK(hipMemcpyAsync(d_buf, h, slice, hipMemcpyHostToDevice, stream));
          HIPCHK(hipStreamSynchronize(stream));
          const double ms =
              std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
          total += ms;
          worst = std::max(worst, ms);
        }
        const double avg = total / double(nslices);
        std::printf("     %-28s %s frio: media %7.2f ms (%5.1f GB/s), pior %7.2f ms\n", f.name, dir,
                    avg, double(slice) / avg / 1e6, worst);
      };
      run("D2H", true);
      run("H2D", false);
      // segunda passada: mesmas regioes, agora quentes (TLB/paginas ja tocadas)
      {
        double total = 0;
        for (size_t s = 0; s < nslices; ++s) {
          auto t0 = std::chrono::steady_clock::now();
          HIPCHK(hipMemcpyAsync(pool + s * slice, d_buf, slice, hipMemcpyDeviceToHost, stream));
          HIPCHK(hipStreamSynchronize(stream));
          total += std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
        }
        const double avg = total / double(nslices);
        std::printf("     %-28s D2H quente: media %7.2f ms (%5.1f GB/s)\n", f.name, avg,
                    double(slice) / avg / 1e6);
      }
      hipHostFree(pool);
    }
    hipStreamDestroy(stream);
    hipFree(d_buf);
    verdict("P6 copias para pool pinado grande (ver numeros acima)", true);
  }

  // ---------------------------------------------------------------- P6b
  // Fidelidade das copias para o pool pinado, fatia a fatia ate o fim do pool: escreve cada
  // fatia pela GPU (D2H) com um padrao que identifica a fatia, confere do lado do host, e
  // depois rele cada fatia pela GPU (H2D) e confere de novo. Reporta o primeiro offset que
  // falha em cada direcao. Depois repete com duas alocacoes separadas de metade do tamanho,
  // para separar "limite por alocacao" de "limite acumulado de memoria pinada".
  {
    const size_t slice = size_t(16) << 20;   // 16 MiB = 2 Mi doubles
    const size_t nsl = slice / sizeof(double);
    double *d_buf = nullptr;
    HIPCHK(hipMalloc(&d_buf, slice));
    hipStream_t stream;
    HIPCHK(hipStreamCreateWithFlags(&stream, hipStreamNonBlocking));
    std::vector<double> h_tmp(nsl);
    auto check_pool = [&](const char *label, unsigned char *pool, size_t pool_bytes, size_t base_id) {
      const size_t nslices = pool_bytes / slice;
      size_t bad_d2h = 0, first_d2h = size_t(-1), bad_h2d = 0, first_h2d = size_t(-1);
      for (size_t s = 0; s < nslices; ++s) {
        const double tag = double(base_id + s);
        for (size_t i = 0; i < nsl; ++i) h_tmp[i] = tag * 4194304.0 + double(i);
        HIPCHK(hipMemcpy(d_buf, h_tmp.data(), slice, hipMemcpyHostToDevice));
        // sincrono de proposito: a stream non-blocking nao ordena com o H2D do null stream acima
        HIPCHK(hipMemcpy(pool + s * slice, d_buf, slice, hipMemcpyDeviceToHost));
        const double *h = reinterpret_cast<const double *>(pool + s * slice);
        if (s == 0) {
          std::vector<double> chk(nsl);
          HIPCHK(hipMemcpy(chk.data(), d_buf, slice, hipMemcpyDeviceToHost));
          std::printf("     [debug s=0] esperado h[0]=%.1f h[4097]=%.1f | pool h[0]=%.1f h[4097]=%.1f | d_buf->host chk[0]=%.1f chk[4097]=%.1f\n",
                      tag * 4194304.0, tag * 4194304.0 + 4097.0, h[0], h[4097], chk[0], chk[4097]);
        }
        bool ok = true;
        for (size_t i = 0; i < nsl; i += 4097) if (h[i] != tag * 4194304.0 + double(i)) { ok = false; break; }
        if (!ok) { ++bad_d2h; if (first_d2h == size_t(-1)) first_d2h = s; }
      }
      for (size_t s = 0; s < nslices; ++s) {
        const double tag = double(base_id + s);
        HIPCHK(hipMemset(d_buf, 0, slice));
        HIPCHK(hipMemcpy(d_buf, pool + s * slice, slice, hipMemcpyHostToDevice));
        HIPCHK(hipMemcpy(h_tmp.data(), d_buf, slice, hipMemcpyDeviceToHost));
        bool ok = true;
        for (size_t i = 0; i < nsl; i += 4097) if (h_tmp[i] != tag * 4194304.0 + double(i)) { ok = false; break; }
        if (!ok) { ++bad_h2d; if (first_h2d == size_t(-1)) first_h2d = s; }
      }
      std::printf("     %-22s %5zu fatias de 16 MiB: D2H ruins %zu (primeira no offset %.2f GiB), "
                  "H2D ruins %zu (primeira no offset %.2f GiB)\n",
                  label, nslices, bad_d2h,
                  first_d2h == size_t(-1) ? -1.0 : double(first_d2h * slice) / double(1ULL << 30),
                  bad_h2d,
                  first_h2d == size_t(-1) ? -1.0 : double(first_h2d * slice) / double(1ULL << 30));
      return bad_d2h + bad_h2d;
    };
    const size_t pool_bytes = size_t(g_pool_mb) << 20;
    unsigned char *pool = nullptr;
    HIPCHK(hipHostMalloc(reinterpret_cast<void **>(&pool), pool_bytes, hipHostMallocDefault));
    const size_t bad_one = check_pool("uma alocacao", pool, pool_bytes, 0);
    hipHostFree(pool);
    unsigned char *pa = nullptr, *pb = nullptr;
    HIPCHK(hipHostMalloc(reinterpret_cast<void **>(&pa), pool_bytes / 2, hipHostMallocDefault));
    HIPCHK(hipHostMalloc(reinterpret_cast<void **>(&pb), pool_bytes / 2, hipHostMallocDefault));
    const size_t bad_a = check_pool("metade A", pa, pool_bytes / 2, 100000);
    const size_t bad_b = check_pool("metade B", pb, pool_bytes / 2, 200000);
    hipHostFree(pa); hipHostFree(pb);
    // pool em pedacos de 1 GiB (o que o store passa a fazer): todos os pedacos tem que copiar
    const size_t piece = size_t(1) << 30;
    const size_t npieces = pool_bytes / piece;
    std::vector<unsigned char *> pieces(npieces, nullptr);
    size_t bad_pieces = 0;
    for (size_t k = 0; k < npieces; ++k)
      HIPCHK(hipHostMalloc(reinterpret_cast<void **>(&pieces[k]), piece, hipHostMallocDefault));
    for (size_t k = 0; k < npieces; ++k)
      bad_pieces += check_pool(k == 0 ? "pedacos de 1 GiB (k=0)" : "  ... k>0", pieces[k], piece, 300000 + 1000 * k);
    for (size_t k = 0; k < npieces; ++k) hipHostFree(pieces[k]);
    std::printf("     %zu pedacos de 1 GiB somando %zu GiB: fatias ruins %zu\n", npieces, pool_bytes >> 30, bad_pieces);
    hipStreamDestroy(stream);
    hipFree(d_buf);
    verdict("P6b pool pinado inteiro copia sem perda (alocacao unica)", bad_one + bad_a + bad_b == 0);
    verdict("P6c pool pinado em pedacos de 1 GiB copia sem perda", bad_pieces == 0);
  }

  // ---------------------------------------------------------------- P7
  // Coerencia do take-out: um kernel OMP escreve o nivel e LOGO EM SEGUIDA o store copia com
  // hipMemcpyAsync D2D. Se a copia do HIP a partir do ponteiro OMP nao enxerga as linhas ainda
  // sujas no L2 do kernel, o nivel copiado mistura valores da iteracao anterior. Compara TODOS
  // os elementos, em varias iteracoes com valores diferentes, para tres formas de take-out.
  {
    auto *d_omp = static_cast<double *>(omp_target_alloc(bytes, omp_dev));
    double *d_dst = nullptr;
    HIPCHK(hipMalloc(&d_dst, bytes));
    hipStream_t stream;
    HIPCHK(hipStreamCreateWithFlags(&stream, hipStreamNonBlocking));
    std::vector<double> host(N);
    const int iters = 20;
    struct Way { const char *name; int id; };
    const Way ways[] = {{"hipMemcpyAsync D2D (store v1)", 0},
                        {"omp_target_memcpy D2D", 1},
                        {"kernel OMP is_device_ptr", 2}};
    for (const Way &w : ways) {
      size_t bad_total = 0, bad_iters = 0;
      for (int it = 1; it <= iters; ++it) {
        const double base = 1000.0 * it;
#pragma omp target teams distribute parallel for is_device_ptr(d_omp) device(omp_dev)
        for (size_t i = 0; i < N; ++i)
          d_omp[i] = base + double(i & 4095);
        // (a regiao acima e sincrona: ao voltar, o kernel terminou do ponto de vista do host)
        if (w.id == 0) {
          HIPCHK(hipMemcpyAsync(d_dst, d_omp, bytes, hipMemcpyDeviceToDevice, stream));
          HIPCHK(hipStreamSynchronize(stream));
        } else if (w.id == 1) {
          omp_target_memcpy(d_dst, d_omp, bytes, 0, 0, omp_dev, omp_dev);
        } else {
#pragma omp target teams distribute parallel for is_device_ptr(d_omp, d_dst) device(omp_dev)
          for (size_t i = 0; i < N; ++i)
            d_dst[i] = d_omp[i];
        }
        HIPCHK(hipMemcpy(host.data(), d_dst, bytes, hipMemcpyDeviceToHost));
        size_t bad = 0;
        for (size_t i = 0; i < N; ++i)
          if (host[i] != base + double(i & 4095)) ++bad;
        bad_total += bad;
        if (bad) ++bad_iters;
      }
      std::printf("     %-32s iteracoes com erro %zu/%d, elementos errados %zu de %zu\n", w.name,
                  bad_iters, iters, bad_total, size_t(N) * iters);
      if (w.id == 0) verdict("P7 take-out hipMemcpyAsync D2D coerente com kernel OMP", bad_total == 0);
    }
    hipStreamDestroy(stream);
    hipFree(d_dst); omp_target_free(d_omp, omp_dev);
  }

  verdict("P4 link amdclang++ OMP-offload + libarcto(hipcc)", true, "(este binario)");
  std::printf(g_fail ? "== PROBE: FALHOU ==\n" : "== PROBE: TUDO PASSOU ==\n");
  return g_fail;
}
