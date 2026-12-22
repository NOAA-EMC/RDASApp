#include "ijedi/Io/fv3-restart/FV3RegionalRestart.h"

#include <mpi.h>
#include <netcdf.h>
#include <netcdf_par.h>
#include <sys/stat.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <memory>
#include <numeric>
#include <string>
#include <vector>

#include "atlas/array.h"
#include "atlas/field.h"

#include "eckit/exception/Exceptions.h"

#include "oops/util/abor1_cpp.h"
#include "oops/util/Logger.h"

#include "ijedi/Geometry/fv3/GeometryFV3.h"
#include "ijedi/Geometry/Geometry.h"
#include "ijedi/Io/fv3-restart/FV3RegionalRestartUtils.h"
#include "ijedi/Io/fv3-restart/IoFV3Restart.h"
#include "ijedi/Io/fv3-restart/TwoPhaseScatterGather.h"

namespace ijedi
{
namespace fv3regional
{
namespace
{
// The two-phase decomposition of the geometry, set up once and then kept by its GeometryFV3
const TwoPhaseDecomposition &decomposition(const Geometry &geom, MPI_Comm comm,
                                           const RegionalGrid &g)
{
  const auto *fv3Geom = dynamic_cast<const GeometryFV3 *>(&geom.geometryImpl());
  if (fv3Geom == nullptr) ABORT("fv3 regional restart: the geometry is not an FV3 geometry");
  std::shared_ptr<TwoPhaseDecomposition> &decomp = fv3Geom->regionalIoDecomposition();
  if (!decomp) decomp = std::make_shared<TwoPhaseDecomposition>(comm, g);
  return *decomp;
}
}  // namespace

// -------------------------------------------------------------------------------------------------

void readRestart(const Geometry &geom, const IoFV3RestartParameters &params,
                 atlas::FieldSet &x, const eckit::LocalConfiguration &ioNames,
                 const eckit::LocalConfiguration &ioScaling)
{
  if (!params.ignore_checksum.value())
  {
    throw eckit::UserError("fv3 restart: checksum verification is not supported with "
                           "regional restart: true; use the FMS path to verify checksums", Here());
  }
  const RegionalGrid g = regionalGrid(geom);
  const MPI_Comm comm = MPI_Comm_f2c(geom.comm().communicator());
  int rank;
  MPI_Comm_rank(comm, &rank);
  const std::vector<std::string> paths = restartFilePaths(params);

  // Variables to read. Without ps in the files, ps is computed from delp, which is read in its
  // place (into a work array when delp itself is not a field).
  const bool psFromDelp = x.has(psName) && !params.psinfile.value();
  const bool haveDelp = x.has(delpName);
  std::vector<RestartVar> vars;
  for (const auto &field : x)
  {
    const std::string name = field.name();
    if (name == psName && psFromDelp) continue;
    const int nlev = field.shape(1);
    vars.push_back({name, ioName(name, ioNames),
                    ioFile(name, nlev), nlev, true});
  }
  if (psFromDelp && !haveDelp)
  {
    vars.push_back({delpName, ioName(delpName, ioNames),
                    ioFile(delpName, g.npz), g.npz, false});
  }
  sortByFile(vars);
  const int nvars = static_cast<int>(vars.size());
  std::vector<int> nlevs;
  for (const RestartVar &v : vars) nlevs.push_back(v.nlev);

  const IoPlan plan = planIo(comm, nlevs);
  const std::vector<Slab> slabs = slabList(plan);
  const int myVar = plan.mine.var;
  const int myLbegin = plan.mine.lbegin;
  const size_t nGlobal = g.nGlobal();

  // Slab owners read their levels whole, in the file's precision
  std::vector<float> slabF;
  std::vector<double> slabD;
  int myType = 0;
  MPI_Comm readComm;
  MPI_Comm_split(comm, myVar >= 0 ? vars[myVar].file : MPI_UNDEFINED, rank, &readComm);
  if (myVar >= 0)
  {
    const RestartVar &v = vars[myVar];
    const std::string &path = paths[v.file];
    MPI_Info info;
    MPI_Info_create(&info);
    MPI_Info_set(info, "romio_cb_read", "disable");
    int ncid;
    // Parallel open (no HDF5 file locking), else a plain open for formats it does not support
    int status = nc_open_par(path.c_str(), NC_NOWRITE, readComm, info, &ncid);
    const bool parallel = (status == NC_NOERR);
    if (!parallel) status = nc_open(path.c_str(), NC_NOWRITE, &ncid);
    ncCheck(comm, status, "nc_open", v.ioName, path);
    int varid;
    ncCheck(comm, nc_inq_varid(ncid, v.ioName.c_str(), &varid), "nc_inq_varid", v.ioName, path);
    if (parallel)
    {
      ncCheck(comm, nc_var_par_access(ncid, varid, NC_INDEPENDENT), "nc_var_par_access",
              v.ioName, path);
    }
    const VarShape shape = inquireVarShape(ncid, varid, v.ioName);
    const std::string error = checkVarShape(shape, v.ioName, g, v.nlev);
    if (!error.empty()) ABORT(error + " in file " + path);
    myType = shape.type;

    const size_t nmine = plan.mine.lend - myLbegin + 1;
    std::vector<size_t> start, count;
    if (myType == NC_FLOAT)
      slabF.resize(nmine * nGlobal);
    else
      slabD.resize(nmine * nGlobal);
    for (size_t l = 0; l < nmine; ++l)
    {
      slabStartCount(shape.ndims, myLbegin + l, 1, g.nx(), g.ny(), start, count);
      if (myType == NC_FLOAT)
        status = nc_get_vara_float(ncid, varid, start.data(), count.data(), &slabF[l * nGlobal]);
      else
        status = nc_get_vara_double(ncid, varid, start.data(), count.data(), &slabD[l * nGlobal]);
      ncCheck(comm, status, "nc_get_vara", v.ioName, path);
    }
    ncCheck(comm, nc_close(ncid), "nc_close", v.ioName, path);
    MPI_Info_free(&info);
  }
  if (readComm != MPI_COMM_NULL) MPI_Comm_free(&readComm);

  // Every rank needs the precision of every variable: it is the precision of its scatter
  std::vector<int> types(nvars, 0);
  if (myVar >= 0) types[myVar] = myType;
  MPI_Allreduce(MPI_IN_PLACE, types.data(), nvars, MPI_INT, MPI_MAX, comm);

  // Scatter the slabs to the compute domains, a batch of them at a time
  std::vector<double> delpWork(psFromDelp && !haveDelp ? g.nLocal() * g.npz : 0);
  {
    const TwoPhaseDecomposition &decomp = decomposition(geom, comm, g);
    const size_t batch = batchSize(plan, params.max_io_batch_size.value());
    const size_t bandSize = decomp.bandSize();
    const size_t nLocal = g.nLocal();
    std::vector<double> bandWork(batch * bandSize);
    std::vector<double> localWork(batch * nLocal);
    std::vector<MPI_Request> reqs(batch);

    for (size_t b0 = 0; b0 < slabs.size(); b0 += batch)
    {
      const size_t nb = std::min(batch, slabs.size() - b0);
      for (size_t b = 0; b < nb; ++b)
      {
        const Slab &s = slabs[b0 + b];
        const size_t offset = static_cast<size_t>(s.level - myLbegin) * nGlobal;
        if (types[s.var] == NC_FLOAT)
        {
          decomp.scatterPhase1<float>(s.owner, s.owner == rank ? &slabF[offset] : nullptr,
                                      slot<float>(bandWork, b, bandSize), &reqs[b]);
        } else {
          decomp.scatterPhase1<double>(s.owner, s.owner == rank ? &slabD[offset] : nullptr,
                                       slot<double>(bandWork, b, bandSize), &reqs[b]);
        }
      }
      MPI_Waitall(nb, reqs.data(), MPI_STATUSES_IGNORE);
      for (size_t b = 0; b < nb; ++b)
      {
        const Slab &s = slabs[b0 + b];
        if (types[s.var] == NC_FLOAT)
        {
          decomp.scatterPhase2<float>(s.owner, slot<float>(bandWork, b, bandSize),
                                      slot<float>(localWork, b, nLocal), &reqs[b]);
        } else {
          decomp.scatterPhase2<double>(s.owner, slot<double>(bandWork, b, bandSize),
                                       slot<double>(localWork, b, nLocal), &reqs[b]);
        }
      }
      MPI_Waitall(nb, reqs.data(), MPI_STATUSES_IGNORE);

      // Into the fields (owned nodes come first, i fastest), in model precision, scaled
      for (size_t b = 0; b < nb; ++b)
      {
        const Slab &s = slabs[b0 + b];
        const RestartVar &v = vars[s.var];
        const double scale = ioScale(v.field, ioScaling);
        const float *localF = slot<float>(localWork, b, nLocal);
        const double *localD = slot<double>(localWork, b, nLocal);
        const bool isFloat = (types[s.var] == NC_FLOAT);
        if (v.inFieldset)
        {
          auto view = atlas::array::make_view<double, 2>(x.field(v.field));
          for (size_t n = 0; n < nLocal; ++n)
          {
            view(n, s.level) = scale * (isFloat ? localF[n] : localD[n]);
          }
        } else {
          double *dst = &delpWork[s.level * nLocal];
          for (size_t n = 0; n < nLocal; ++n) dst[n] = scale * (isFloat ? localF[n] : localD[n]);
        }
      }
    }
  }

  // Compute ps from delp
  if (psFromDelp)
  {
    auto ps = atlas::array::make_view<double, 2>(x.field(psName));
    const size_t nLocal = g.nLocal();
    for (size_t n = 0; n < nLocal; ++n) ps(n, 0) = g.ptop;
    if (haveDelp)
    {
      const auto delp = atlas::array::make_view<const double, 2>(x.field(delpName));
      for (size_t n = 0; n < nLocal; ++n)
        for (int k = 0; k < g.npz; ++k) ps(n, 0) += delp(n, k);
    } else {
      for (int k = 0; k < g.npz; ++k)
        for (size_t n = 0; n < nLocal; ++n) ps(n, 0) += delpWork[k * nLocal + n];
    }
  }

  for (auto &field : x)
  {
    auto view = atlas::array::make_view<double, 2>(field);
    fillRegionalBoundary(g, view);
  }
}

// -------------------------------------------------------------------------------------------------

void writeRestart(const Geometry &geom, const IoFV3RestartParameters &params,
                  const atlas::FieldSet &x, const eckit::LocalConfiguration &ioNames,
                  const eckit::LocalConfiguration &ioScaling)
{
  const RegionalGrid g = regionalGrid(geom);
  const MPI_Comm comm = MPI_Comm_f2c(geom.comm().communicator());
  int rank;
  MPI_Comm_rank(comm, &rank);
  const std::vector<std::string> paths = restartFilePaths(params);

  // Writing into existing files keeps their variables' precision, and writes only the fields
  // listed in "fields to write", if any. ps is not in the model's restart files there; when
  // creating files it is written to sfc_data, as in the FMS path.
  const bool intoExisting = params.write_into_existing_files.value();
  const std::string precision =
      intoExisting ? std::string("native") : params.default_output_precision.value();
  if (precision != "native" && precision != "32bit" && precision != "64bit")
  {
    throw eckit::UserError("fv3 restart: unrecognized \"default output precision\" " +
                           precision + "; valid options are native, 32bit and 64bit", Here());
  }
  std::vector<std::string> fieldsToWrite;
  if (intoExisting && params.fields_to_write.value())
  {
    fieldsToWrite = *params.fields_to_write.value();
  }

  std::vector<RestartVar> vars;
  for (int i = 0; i < x.size(); ++i)
  {
    const atlas::Field &field = x.field(i);
    const std::string name = field.name();
    if (intoExisting && name == psName) continue;
    if (!fieldsToWrite.empty() &&
        std::find(fieldsToWrite.begin(), fieldsToWrite.end(), name) == fieldsToWrite.end())
    {
      continue;
    }
    const int nlev = field.shape(1);
    vars.push_back({name, ioName(name, ioNames),
                    ioFile(name, nlev), nlev, true});
  }
  sortByFile(vars);
  const int nvars = static_cast<int>(vars.size());

  // Whether each file exists, decided on one rank so that every rank takes the same branch
  std::vector<int> fileExists(paths.size(), 0);
  std::vector<int64_t> fileSize(paths.size(), 0);
  if (rank == 0)
  {
    for (const RestartVar &v : vars)
    {
      struct stat st;
      if (stat(paths[v.file].c_str(), &st) == 0)
      {
        fileExists[v.file] = 1;
        fileSize[v.file] = st.st_size;
      }
    }
  }
  MPI_Bcast(fileExists.data(), fileExists.size(), MPI_INT, 0, comm);
  MPI_Bcast(fileSize.data(), fileSize.size(), MPI_INT64_T, 0, comm);
  const std::string fieldsStr = fieldsToWrite.empty() ? "ALL fields" : "specified fields";
  for (size_t v = 0; v < vars.size(); ++v)
  {
    const int file = vars[v].file;
    if (v > 0 && vars[v - 1].file == file) continue;
    const std::string &path = paths[file];
    if (fileExists[file] && fileSize[file] == 0)
    {
      if (intoExisting)
      {
        throw eckit::UserError("fv3 restart: \"write into existing files\" but file is empty: " +
                               path, Here());
      }
      oops::Log::warning() << "fv3 restart: file exists but is empty, creating it from scratch: "
                           << path << std::endl;
      fileExists[file] = 0;  // created from scratch
    }
    if (intoExisting && !fileExists[file])
    {
      throw eckit::UserError("fv3 restart: \"write into existing files\" but file does not exist: "
                             + path, Here());
    }
    std::string action;
    if (intoExisting)
      action = "Replace " + fieldsStr + " in existing file.";
    else if (fileExists[file])
      action = "Clobber existing file and write " + fieldsStr + " (" + precision + ").";
    else
      action = "Create new file and write " + fieldsStr + " (" + precision + ").";
    oops::Log::info() << action << " " << path << std::endl;
  }

  // Storage precision of each variable: the existing file's, else from "default output precision"
  // (native is the model's double precision)
  std::vector<int> types(nvars, precision == "32bit" ? NC_FLOAT : NC_DOUBLE);
  if (intoExisting) std::fill(types.begin(), types.end(), 0);

  std::vector<int> nlevs;
  for (const RestartVar &v : vars) nlevs.push_back(v.nlev);
  if (nvars > 0)
  {
    const IoPlan plan = planIo(comm, nlevs);
    const std::vector<Slab> slabs = slabList(plan);
    const int myVar = plan.mine.var;
    const int myLbegin = plan.mine.lbegin;
    const size_t nmine = myVar >= 0 ? plan.mine.lend - myLbegin + 1 : 0;
    const size_t nGlobal = g.nGlobal();

    // The slab owners of each file, and the variables of that file [vbegin, vend)
    MPI_Comm writeComm;
    MPI_Comm_split(comm, myVar >= 0 ? vars[myVar].file : MPI_UNDEFINED, rank, &writeComm);
    size_t vbegin = 0, vend = 0;
    std::string path;
    if (myVar >= 0)
    {
      path = paths[vars[myVar].file];
      vbegin = myVar;
      while (vbegin > 0 && vars[vbegin - 1].file == vars[myVar].file) --vbegin;
      vend = myVar;
      while (vend < vars.size() && vars[vend].file == vars[myVar].file) ++vend;
    }

    // Writing into existing files: the owners open each file once, in parallel, and check it
    // before anything is gathered or changed. It stays open until its data are written.
    int ncid = -1;
    MPI_Info info = MPI_INFO_NULL;
    if (myVar >= 0)
    {
      MPI_Info_create(&info);
      MPI_Info_set(info, "romio_cb_write", "disable");
    }
    if (intoExisting && myVar >= 0)
    {
      const RestartVar &v = vars[myVar];
      int writeRank;
      MPI_Comm_rank(writeComm, &writeRank);
      if (writeRank == 0) addMissingVariables(comm, path, vars, vbegin, vend, g);
      MPI_Barrier(writeComm);
      ncCheck(comm, nc_open_par(path.c_str(), NC_WRITE, writeComm, info, &ncid), "nc_open_par",
              v.ioName, path);
      int varid;
      int status = nc_inq_varid(ncid, v.ioName.c_str(), &varid);
      if (status != NC_NOERR)
      {
        ABORT("variable " + v.ioName + " is not in " + path);
      }
      const VarShape shape = inquireVarShape(ncid, varid, v.ioName);
      const std::string error = checkVarShape(shape, v.ioName, g, v.nlev);
      if (!error.empty()) ABORT(error + " in file " + path);
      types[myVar] = shape.type;
      // Collective: all owners of the file go through its variables in the same order
      for (size_t w = vbegin; w < vend; ++w)
      {
        status = nc_inq_varid(ncid, vars[w].ioName.c_str(), &varid);
        if (status == NC_NOERR) status = nc_var_par_access(ncid, varid, NC_INDEPENDENT);
        ncCheck(comm, status, "nc_var_par_access", vars[w].ioName, path);
      }
    }
    if (intoExisting)
    {
      MPI_Allreduce(MPI_IN_PLACE, types.data(), nvars, MPI_INT, MPI_MAX, comm);
    }

    // Gather the compute domains into the owners' slabs, in the file's precision
    std::vector<float> slabF;
    std::vector<double> slabD;
    if (myVar >= 0)
    {
      if (types[myVar] == NC_FLOAT)
        slabF.resize(nmine * nGlobal);
      else
        slabD.resize(nmine * nGlobal);
    }
    {
      const TwoPhaseDecomposition &decomp = decomposition(geom, comm, g);
      const size_t batch = batchSize(plan, params.max_io_batch_size.value());
      const size_t bandSize = decomp.bandSize();
      const size_t nLocal = g.nLocal();
      std::vector<double> bandWork(batch * bandSize);
      std::vector<double> localWork(batch * nLocal);
      std::vector<MPI_Request> reqs(batch);

      for (size_t b0 = 0; b0 < slabs.size(); b0 += batch)
      {
        const size_t nb = std::min(batch, slabs.size() - b0);
        for (size_t b = 0; b < nb; ++b)
        {
          const Slab &s = slabs[b0 + b];
          const RestartVar &v = vars[s.var];
          double scale = ioScale(v.field, ioScaling);
          if (scale == 0.0) scale = 1.0;
          const auto view = atlas::array::make_view<const double, 2>(x.field(v.field));
          if (types[s.var] == NC_FLOAT)
          {
            float *local = slot<float>(localWork, b, nLocal);
            for (size_t n = 0; n < nLocal; ++n) local[n] = view(n, s.level) / scale;
            decomp.gatherPhase1<float>(s.owner, local, slot<float>(bandWork, b, bandSize),
                                       &reqs[b]);
          } else {
            double *local = slot<double>(localWork, b, nLocal);
            for (size_t n = 0; n < nLocal; ++n) local[n] = view(n, s.level) / scale;
            decomp.gatherPhase1<double>(s.owner, local, slot<double>(bandWork, b, bandSize),
                                        &reqs[b]);
          }
        }
        MPI_Waitall(nb, reqs.data(), MPI_STATUSES_IGNORE);
        for (size_t b = 0; b < nb; ++b)
        {
          const Slab &s = slabs[b0 + b];
          const size_t offset = static_cast<size_t>(s.level - myLbegin) * nGlobal;
          if (types[s.var] == NC_FLOAT)
          {
            decomp.gatherPhase2<float>(s.owner, slot<float>(bandWork, b, bandSize),
                                       s.owner == rank ? &slabF[offset] : nullptr, &reqs[b]);
          } else {
            decomp.gatherPhase2<double>(s.owner, slot<double>(bandWork, b, bandSize),
                                        s.owner == rank ? &slabD[offset] : nullptr, &reqs[b]);
          }
        }
        MPI_Waitall(nb, reqs.data(), MPI_STATUSES_IGNORE);
      }
    }

    if (myVar >= 0)
    {
      int writeRank;
      MPI_Comm_rank(writeComm, &writeRank);

      // Checksums of the variables of the file, summed over its owners
      std::vector<uint64_t> sums(vend - vbegin, 0);
      sums[myVar - vbegin] = (types[myVar] == NC_FLOAT) ? checksum(slabF.data(), slabF.size())
                                                        : checksum(slabD.data(), slabD.size());
      MPI_Allreduce(MPI_IN_PLACE, sums.data(), sums.size(), MPI_UINT64_T, MPI_SUM, writeComm);

      if (!intoExisting)
      {
        // Align the chunks to the Lustre stripe size
        nc_set_alignment(0, params.lustre_stripe_size.value());
        // Stripe the file over a share of 32 OSTs proportional to its levels
        const int totalLevels = std::accumulate(nlevs.begin(), nlevs.end(), 0);
        const int fileLevels = std::accumulate(nlevs.begin() + vbegin, nlevs.begin() + vend, 0);
        const int osts = std::max(1, static_cast<int>(std::lround(32.0 * fileLevels /
                                                                  totalLevels)));
        MPI_Info_set(info, "striping_factor", std::to_string(osts).c_str());
        MPI_Info_set(info, "striping_unit",
                     std::to_string(params.lustre_stripe_size.value()).c_str());
        if (writeRank == 0)
        {
          createRestartFile(comm, path, vars[myVar].file, vars, vbegin, vend, types, sums, g,
                            info);
        }
        MPI_Barrier(writeComm);
        // Have every node's file system client see the new file before HDF5 opens it
        {
          std::ifstream touch(path);
        }
        MPI_Barrier(writeComm);
        ncCheck(comm, nc_open_par(path.c_str(), NC_WRITE, writeComm, info, &ncid), "nc_open_par",
                vars[myVar].ioName, path);
      }

      // Every owner of the file goes through all its variables; only the owner of a variable's
      // levels writes data, the others write nothing.
      for (size_t w = vbegin; w < vend; ++w)
      {
        int varid, ndims;
        ncCheck(comm, nc_inq_varid(ncid, vars[w].ioName.c_str(), &varid), "nc_inq_varid",
                vars[w].ioName, path);
        ncCheck(comm, nc_var_par_access(ncid, varid, NC_INDEPENDENT), "nc_var_par_access",
                vars[w].ioName, path);
        ncCheck(comm, nc_inq_varndims(ncid, varid, &ndims), "nc_inq_varndims", vars[w].ioName,
                path);
        std::vector<size_t> start(ndims, 0), count(ndims, 0);
        if (static_cast<int>(w) == myVar)
        {
          slabStartCount(ndims, myLbegin, nmine, g.nx(), g.ny(), start, count);
        }
        const float dummyF = 0.0f;
        const double dummyD = 0.0;
        int status;
        if (types[w] == NC_FLOAT)
        {
          status = nc_put_vara_float(ncid, varid, start.data(), count.data(),
                                     static_cast<int>(w) == myVar ? slabF.data() : &dummyF);
        } else {
          status = nc_put_vara_double(ncid, varid, start.data(), count.data(),
                                      static_cast<int>(w) == myVar ? slabD.data() : &dummyD);
        }
        ncCheck(comm, status, "nc_put_vara", vars[w].ioName, path);
      }
      ncCheck(comm, nc_close(ncid), "nc_close", "-", path);
      MPI_Info_free(&info);

      // Writing into an existing file: update the checksums through a serial open, after the
      // parallel close. Metadata are never changed on the parallel handle.
      if (intoExisting)
      {
        MPI_Barrier(writeComm);
        if (writeRank == 0)
        {
          ncCheck(comm, nc_open(path.c_str(), NC_WRITE, &ncid), "nc_open", "-", path);
          ncCheck(comm, nc_redef(ncid), "nc_redef", "-", path);
          for (size_t w = vbegin; w < vend; ++w)
          {
            int varid;
            ncCheck(comm, nc_inq_varid(ncid, vars[w].ioName.c_str(), &varid), "nc_inq_varid",
                    vars[w].ioName, path);
            putText(comm, ncid, varid, "checksum", checksumString(sums[w - vbegin]), path);
          }
          ncCheck(comm, nc_enddef(ncid), "nc_enddef", "-", path);
          ncCheck(comm, nc_close(ncid), "nc_close", "-", path);
        }
      }
      // Restore the default alignment (the setting is global and would pad later files)
      nc_set_alignment(1, 1);
      MPI_Comm_free(&writeComm);
    }
  }

  // Date and time in coupler.res, as the FMS path writes it
  if (rank == 0 && !params.skip_coupler_file.value())
  {
    std::FILE *f = std::fopen(paths[kCplr].c_str(), "w");
    if (f == nullptr) throw eckit::WriteError("fv3 restart: cannot write " + paths[kCplr], Here());
    std::fprintf(f, "%6d        %s\n", params.calendar_type.value(),
                 "(Calendar: no_calendar=0, thirty_day_months=1, julian=2, gregorian=3, noleap=4)");
    std::fprintf(f, "%6d%6d%6d%6d%6d%6d        %s\n", 0, 0, 0, 0, 0, 0,
                 "Model start time:   year, month, day, hour, minute, second");
    std::fprintf(f, "%6d%6d%6d%6d%6d%6d        %s\n", 0, 0, 0, 0, 0, 0,
                 "Current model time: year, month, day, hour, minute, second");
    std::fclose(f);
  }
}

// -------------------------------------------------------------------------------------------------

}  // namespace fv3regional
}  // namespace ijedi
