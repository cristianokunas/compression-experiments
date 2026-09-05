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
static void verdict(const char *name, bool ok, const char *detail = "") {
  std::printf("%s %s %s\n", ok ? "PASS" : "FAIL", name, detail);
  if (!ok)
    g_fail = 1;
}

int main() {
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

    arctoStatus_t sc =
        arctoBatchedLZ4CompressAsync(d_in_ptrs, d_in_sz, chunk, nchunks, temp, temp_bytes,
                                     d_out_ptrs, d_out_sz, arctoBatchedLZ4DefaultOpts, 0);
    HIPCHK(hipDeviceSynchronize());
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

  verdict("P4 link amdclang++ OMP-offload + libarcto(hipcc)", true, "(este binario)");
  std::printf(g_fail ? "== PROBE: FALHOU ==\n" : "== PROBE: TUDO PASSOU ==\n");
  return g_fail;
}
