
## MITprof data strcutures

using NCDatasets
using Dates

"""
   ProfileNative

Container for a multivariate profile read from a GDAC Argo file.

- 1D arrays: lon,lat,ymd,hms,pnum_txt,direc,DATA_MODE,isBAD
- scalar: date (`DateTime`, or `missing`)
- 2D arrays: T,S,pressure,depth,T_ERR,SERR
"""
struct ProfileNative
    lon
    lat
    date
    ymd
    hms
    T
    S
    pressure
    depth
    T_ERR
    S_ERR
    pnum_txt
    direc
    DATA_MODE
    isBAD
end

"""
   ProfileNative

Container for a multivariate profile in MITprof format.

- 2D arrays: T,S,Testim,Sestim,Tweight,Sweight,Ttest,Stest,T_ERR,SERR
"""
struct ProfileStandard
    T
    Testim
    Tweight
    Ttest
    T_ERR
    S
    Sestim
    Sweight
    Stest
    S_ERR
end

ProfileStandard(nz::Int) = ProfileStandard(
    Array{Union{Float64,Missing},1}(undef,nz),
    Array{Union{Float64,Missing},1}(undef,nz),
    Array{Union{Float64,Missing},1}(undef,nz),
    Array{Union{Float64,Missing},1}(undef,nz),
    Array{Union{Float64,Missing},1}(undef,nz),
    Array{Union{Float64,Missing},1}(undef,nz),
    Array{Union{Float64,Missing},1}(undef,nz),
    Array{Union{Float64,Missing},1}(undef,nz),
    Array{Union{Float64,Missing},1}(undef,nz),
    Array{Union{Float64,Missing},1}(undef,nz)
)


"""
   MITprofStandard

Container for a MITprof format file data.

- filename : file name
- 1D arrays: lon,lat,date,depth,ID
- 2D arrays: T,S,Te,Se,Tw,Sw
"""
struct MITprofStandard
    filename
    lon
    lat
    date
    depth
    ID
    #
    T
    Te
    Tw
    S
    Se
    Sw
end

"""
   MITprofStandard

Create a `MITprofStandard` view of an MITprof file.

With `lazy=false` (default) all fields are arrays, and `date` is always a vector of `DateTime` 
(files with empty `units` store a `datenum` ; those are converted, see `toDateTime`).
With `lazy=true` the fields are NetCDF variables, so `date` is a `DateTime` vector only if 
the file has CF time `units` (see `MITprof.convert_prof_date!` for older files).

```
fil="nc/5903955_MITprof.nc"
mp=MITprof.MITprofStandard(fil)
```
"""
function MITprofStandard(fil::String; lazy=false)
    ds=Dataset(fil)
    np=size(ds["prof_lon"])
    da=ds["prof_date"]

    ID=try
        if haskey(ds,"prof_descr")
         ID=ds["prof_descr"][:,:]
         [parse(Int,prod(ID[:,a])) for a in 1:size(ID,2)]
        else
          ds["prof_ID"][:]
        end
    catch
	@warn "missing IDs"
        zeros(np)
    end
    Te=(haskey(ds,"prof_Testim") ? "prof_Testim" : "prof_TeccoV4R2clim")
    Se=(haskey(ds,"prof_Sestim") ? "prof_Sestim" : "prof_SeccoV4R2clim")
    if lazy
    MITprofStandard(fil,
        ds["prof_lon"],ds["prof_lat"],da,ds["prof_depth"],ID,
        ds["prof_T"],ds[Te],ds["prof_Tweight"],
        ds["prof_S"],ds[Se],ds["prof_Sweight"]
        )
    else
    MITprofStandard(fil,
        Array(ds["prof_lon"]),Array(ds["prof_lat"]),
        toDateTime(Array(da)),Array(ds["prof_depth"]),ID,
        Array(ds["prof_T"]),Array(ds[Te]),Array(ds["prof_Tweight"]),
        Array(ds["prof_S"]),Array(ds[Se]),Array(ds["prof_Sweight"]))
    end
end

## MITprof `prof_date` convention : days since 2000-01-01T00:00:00 (proleptic Gregorian, UTC).
## This is the single place where that convention is defined. Dates before 2000 are negative.
## Older files (ArgoData < this change, and MATLAB MITprof) store a MATLAB `datenum` instead,
## i.e. day 1.0 is 0000-01-01 (so 1970-01-01 is 719529.0), with empty `units`.

"Reference date of `prof_date` : `datetime2days(DATE_EPOCH)==0.0`"
const DATE_EPOCH = DateTime(2000,1,1)
"CF `units` of `prof_date`"
const DATE_UNITS = "days since 2000-01-01 00:00:00"
"CF `calendar` of `prof_date` ; proleptic since Julia `DateTime` is (`standard` mixes in the Julian calendar before 1582)."
const DATE_CALENDAR = "proleptic_gregorian"
"`long_name` of `prof_date`"
const DATE_LONG_NAME = "Days since Jan-1-2000 (UTC)"

"""
    datetime2days(t::DateTime)

Day number of `t` in the `prof_date` convention (days since `DATE_EPOCH`, negative before it).
"""
datetime2days(t::DateTime)=(t-DATE_EPOCH).value/86400/1000

"""
    days2datetime(d)

Inverse of `datetime2days` (millisecond resolution).
"""
days2datetime(d)=DATE_EPOCH+Millisecond(round(Int64,d*86_400_000))

## legacy convention (MATLAB `datenum`) : only used to read and convert older files

"Legacy reference date : `datenum(DATENUM_EPOCH)==1.0`"
const DATENUM_EPOCH = DateTime(0,1,1)
"`datenum` of `DATE_EPOCH` ; add or subtract to go between the two conventions."
const DATENUM_OFFSET = (DATE_EPOCH-DATENUM_EPOCH).value/86400/1000+1

"""
    datenum(t::DateTime)

MATLAB-style day number of `t` (`datenum(DateTime(1970,1,1))==719529.0`).
"""
datenum(t::DateTime)=(t-DATENUM_EPOCH).value/86400/1000+1

"""
    datenum2datetime(d)

Inverse of `datenum` (millisecond resolution).
"""
datenum2datetime(d)=DATENUM_EPOCH+Millisecond(round(Int64,(d-1)*86_400_000))

"""
    toDateTime(dt)

Convert `prof_date` to `DateTime`. If NCDatasets already decoded it (CF `units`) it is passed 
through as is. Plain numbers are taken to be `datenum` as in older files (empty `units`).
"""
toDateTime(dt::NCDatasets.CFVariable)=toDateTime(Array(dt))
toDateTime(d::AbstractArray{<:Union{Missing,DateTime}})=d
#0.0 is the placeholder for a missing date in older files ; the element type does not depend on the data
toDateTime(d::AbstractArray)=Union{Missing,DateTime}[(ismissing(x)||x==0) ? missing : datenum2datetime(x) for x in d]

blue_color=:yellow

function Base.show(io::IO, mp::MITprofStandard)
    printstyled(io, "File name is ",color=:normal)
    printstyled(io, "$(basename(mp.filename)) \n",color=blue_color)
    printstyled(io, "List of variables : \n",color=:normal)
    #
    printstyled(io, "  lon   is ",color=:normal)
    printstyled(io, "$(size(mp.lon)) \n",color=blue_color)
    printstyled(io, "  lat   is ",color=:normal)
    printstyled(io, "$(size(mp.lat)) \n",color=blue_color)
    printstyled(io, "  date  is ",color=:normal)
    printstyled(io, "$(size(mp.date)) \n",color=blue_color)
    printstyled(io, "  depth is ",color=:normal)
    printstyled(io, "$(size(mp.depth)) \n",color=blue_color)
    printstyled(io, "  ID    is ",color=:normal)
    printstyled(io, "$(size(mp.ID)) \n",color=blue_color)
    #
    printstyled(io, "  T     is ",color=:normal)
    printstyled(io, "$(size(mp.T)) \n",color=blue_color)
    printstyled(io, "  Te    is ",color=:normal)
    printstyled(io, "$(size(mp.Te)) \n",color=blue_color)
    printstyled(io, "  Tw    is ",color=:normal)
    printstyled(io, "$(size(mp.Tw)) \n",color=blue_color)
    printstyled(io, "  S     is ",color=:normal)
    printstyled(io, "$(size(mp.S)) \n",color=blue_color)
    printstyled(io, "  Se    is ",color=:normal)
    printstyled(io, "$(size(mp.Se)) \n",color=blue_color)
    printstyled(io, "  Sw    is ",color=:normal)
    printstyled(io, "$(size(mp.Sw))",color=blue_color)
    #
    return
end

##

struct OneArgoFloat
    ID::Int64
    data::NamedTuple
end

OneArgoFloat() = OneArgoFloat(0,NamedTuple())

import Base: read

"""
    read(x::OneArgoFloat;wmo=2900668)

Note: the first time this method is used, it calls `ArgoData.GDAC.files_list()` 
to get the list of Argo floats from server, and save it to a temporary file.

```
using OceanRobots, ArgoData
read(OneArgoFloat(),wmo=2900668)
```
"""
function read(x::OneArgoFloat;wmo=2900668,files_list="")
    isempty(files_list) ? nothing : @warn "specifycing files_list here is deprecated"
    lst=try
        ArgoFiles.list_floats()
    catch
        println("downloading floats list via ArgoData.jl")
        ArgoFiles.list_floats(list=GDAC.files_list())
    end
    fil=ArgoFiles.download(lst,wmo)
    arr=ArgoFiles.readfile(fil)
    OneArgoFloat(wmo,arr)
end

## Argo_parquet 

import Parquet2, Tables

"""
```
Base.@kwdef struct Argo_pq
    Dataset  ::Parquet2.Dataset
    schema   ::Tables.Schema
    files    ::Vector
    folder   ::String
end
```
"""
Base.@kwdef struct Argo_pq
    Dataset  ::Parquet2.Dataset
    schema   ::Tables.Schema
    files    ::Vector
    folder   ::String
end

function Base.show(io::IO, pq::Argo_pq)
    (; Dataset,schema,files,folder) =pq
    printstyled(io, "  folder    = ",color=:normal)
    printstyled(io, "$(folder) \n",color=blue_color)
    printstyled(io, "  files     = ",color=:normal)
    printstyled(io, "$(length(files)) \n",color=blue_color)
    printstyled(io, "  Dataset   = ",color=:normal)
    printstyled(io, "$(Dataset) \n",color=blue_color)
    printstyled(io, "  schema    = ",color=:normal)
    printstyled(io, "$(schema) \n",color=:green)
  return
end
