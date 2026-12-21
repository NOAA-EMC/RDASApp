/*
 * (C) Copyright 2023 NOAA/NWS/NCEP/EMC
 *
 * This software is licensed under the terms of the Apache Licence Version 2.0
 * which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
 */

#ifndef UFO_FILTERS_OBSFUNCTIONS_OBSERRORBOUNDCONVENTIONAL_H_
#define UFO_FILTERS_OBSFUNCTIONS_OBSERRORBOUNDCONVENTIONAL_H_

#include <memory>
#include <string>
#include <vector>

#include "oops/util/parameters/OptionalParameter.h"
#include "oops/util/parameters/Parameter.h"
#include "oops/util/parameters/Parameters.h"
#include "oops/util/parameters/RequiredParameter.h"

#include "ufo/filters/obsfunctions/ObsFunctionBase.h"
#include "ufo/filters/Variables.h"
#include "ufo/utils/parameters/ParameterTraitsVariable.h"

namespace ufo {

///
/// \brief Options applying to the determination of observation error bounds for conventional
/// observations (with optional saturation specific humidity scaling).
///
class ObsErrorBoundConventionalParameters : public oops::Parameters {
  OOPS_CONCRETE_PARAMETERS(ObsErrorBoundConventionalParameters, Parameters)

 public:
  oops::RequiredParameter<std::string> obsvar{"obsvar", this};
  /// The maximum observation error bound (or multiplier on qsat when scale_by_qsat is true)
  oops::RequiredParameter<float> obserrBoundMax{"obserr_bound_max", this};
  /// The minimum observation error bound (or multiplier on qsat when scale_by_qsat is true)
  oops::RequiredParameter<float> obserrBoundMin{"obserr_bound_min", this};
  /// Multiplicative factor applied to the bounded observation error
  oops::RequiredParameter<float> obserrBoundFactor{"obserr_bound_factor", this};
  /// Optional flag to scale observation error bounds by saturation specific humidity (qsat)
  oops::Parameter<bool> scaleByQsat{"scale_by_qsat", false, this};
};

///
/// \brief Determine the observation error bound for conventional observations by clamping
/// ObsErrorData/<obsvar> between obserr_bound_min and obserr_bound_max (optionally scaled by
/// interpolated GeoVaLs saturation specific humidity) and multiplying by obserr_bound_factor.
///
class ObsErrorBoundConventional : public ObsFunctionBase<float> {
 public:
  explicit ObsErrorBoundConventional(const eckit::LocalConfiguration &);
  ~ObsErrorBoundConventional();

  void compute(const ObsFilterData &,
               ioda::ObsDataVector<float> &) const;
  const ufo::Variables & requiredVariables() const;
 private:
//  ObsErrorBoundConventionalParameters options_;
  std::unique_ptr<ObsErrorBoundConventionalParameters> options_;
  ufo::Variables invars_;
};

// -----------------------------------------------------------------------------

}  // namespace ufo

#endif  // UFO_FILTERS_OBSFUNCTIONS_OBSERRORBOUNDCONVENTIONAL_H_
