
using ArgoData, Test, Suppressor
import MeshArrays, Climatology, Dates, CairoMakie, NCDatasets

ENV["DATADEPS_ALWAYS_ACCEPT"]=true
clim_path=Climatology.MITPROFclim_download()

run_argopy=true
#Sys.ARCH==:aarch64 ? run_argopy=false : nothing

if run_argopy
  using PythonCall, CondaPkg
  @testset "argopy" begin
    @suppress ArgoData.conda(:argopy)
    println(CondaPkg.status())
    argopy=ArgoData.pyimport("argopy")
    println(argopy.status())

    ds_fetcher=argopy.DataFetcher().float(pylist([6902746, 6902747, 6902757, 6902766]))
    ds_points = ds_fetcher.to_xarray()
    ds_profiles = ds_points.argo.point2profile()

    @test true
  end
end

@testset "ArgoData.jl" begin

    files_list=GDAC.files_list()
    GDAC.download_file(files_list[10000,:])

    ftp="ftp://ftp.ifremer.fr/ifremer/argo/dac/"
    fil=GDAC.download_file(files_list[10000,:],"meta",ftp)

    @test isfile(fil)

    tmp=GDAC.grey_list()
    @test isa(tmp,GDAC.DataFrame)

    gridded_fields=GriddedFields.load()
    input_file=GDAC.download_file("aoml",13857)

    output_file=joinpath(dirname(input_file),"13857_MITprof.nc")
    isfile(output_file) ? rm(output_file) : nothing
    output_file=MITprof.format(gridded_fields,input_file)

    @test isfile(output_file)
	
    mp=MITprofStandard(output_file,lazy=true)
    MITprof.write(tempname()*".nc",mp)
    MITprof.write(tempname()*".nc",[mp,mp])
    show(mp)

    @test isa(mp,MITprofStandard)

    #BEGIN prof_date tests
    @testset "prof_date (datenum, CF units)" begin
        DT=Dates.DateTime
        src=NCDatasets.NCDataset(input_file)["JULD"][:]

        # convention : day 1.0 is 0000-01-01, so 1970-01-01 is 719529.0
        @test ArgoData.datenum(DT(1970,1,1))==719529.0
        @test ArgoData.datenum(DT(0,1,1))==1.0
        @test ArgoData.datenum2datetime(719529.0)==DT(1970,1,1)
        for t in (DT(1997,7,29,20,3),DT(2024,12,31,23,59,59),DT(1999,2,28,12))
            @test ArgoData.datenum2datetime(ArgoData.datenum(t))==t
        end

        # last day of the year used to fall into the next year
        f=GriddedFields.monthly_climatology_factors
        @test all(f(ArgoData.datenum(DT(1970,12,31))) .== f(DT(1970,12,31)))
        @test all(f(ArgoData.datenum(DT(1970,6,15,6))) .== f(DT(1970,6,15,6)))

        # new file : CF units, NCDatasets decodes to DateTime, equal to Argo JULD ; numbers are datenum
        NCDatasets.NCDataset(output_file) do ds
            v=ds["prof_date"]
            @test v.var.attrib["units"]==ArgoData.DATENUM_UNITS
            @test v.var.attrib["calendar"]==ArgoData.DATENUM_CALENDAR
            @test eltype(v)==Union{Missing,DT}
            @test Array(v)==src
            @test ArgoData.datenum.(src)==collect(skipmissing(v.var[:]))
        end

        # readers
        @test ArgoData.toDateTime(MITprofStandard(output_file).date)==src
        @test ArgoData.toDateTime(mp.date)==src

        # MITprof.write keeps date values, units and calendar
        for mps in (mp,[mp,mp])
            f1=tempname()*".nc"
            MITprof.write(f1,mps)
            NCDatasets.NCDataset(f1) do ds
                n=(isa(mps,Array) ? 2 : 1)*length(src)
                @test length(ds["prof_date"])==n
                @test Array(ds["prof_date"])==repeat(src,n÷length(src))
                @test ds["prof_date"].var.attrib["units"]==ArgoData.DATENUM_UNITS
                @test ds["prof_date"].var.attrib["calendar"]==ArgoData.DATENUM_CALENDAR
            end
        end

        # in-place fix of files written without CF units
        f2=tempname()*".nc"; cp(output_file,f2)
        NCDatasets.NCDataset(f2,"a") do ds
            ds["prof_date"].var.attrib["units"]=" "
            delete!(ds["prof_date"].var.attrib,"calendar")
        end
        before=NCDatasets.NCDataset(f2) do ds; (ds["prof_date"].var[:],ds["prof_lon"][:]); end
        @test NCDatasets.NCDataset(f2) do ds; eltype(ds["prof_date"]); end==Union{Missing,Float64}
        @test MITprof.fix_prof_date_units!(f2)==:fixed
        NCDatasets.NCDataset(f2) do ds
            @test isequal(ds["prof_date"].var[:],before[1])  #numbers unchanged
            @test isequal(ds["prof_lon"][:],before[2])
            @test Array(ds["prof_date"])==src
        end
        @test MITprof.fix_prof_date_units!(f2)==:already

        # files in an older convention (no +1) are refused, unless forced
        f3=tempname()*".nc"; cp(f2,f3)
        NCDatasets.NCDataset(f3,"a") do ds
            ds["prof_date"].var[:]=ds["prof_date"].var[:] .- 1
            ds["prof_date"].var.attrib["units"]=" "
            delete!(ds["prof_date"].var.attrib,"calendar")
        end
        @test MITprof.fix_prof_date_units!(f3)==:mismatch
        @test NCDatasets.NCDataset(f3) do ds; eltype(ds["prof_date"]); end==Union{Missing,Float64}
        @test MITprof.fix_prof_date_units!(f3,force=true)==:fixed
    end
    #END prof_date tests

    pth=dirname(output_file)
    fil=basename(output_file)
    nt,np,nz,cost=MITprofAnalysis.cost_functions(pth,"prof_T",fil)
    @test isapprox(cost[1],1.491756065)

    ##

    Γ=MeshArrays.GridLoad(ID=:LLC90,option=:light)
    pth=MITprof.default_path

    files=MITprof.download(ids=5,path=pth) #ids=5 for 2002
#    files=["MITprof_Argo_2002.nc"]
    df=MITprofAnalysis.csv_of_positions(pth,Γ,files[1])
    csv_file=joinpath(pth,"profile_positions.csv")
    MITprof.CSV.write(csv_file, df)
    list_v=("prof_T","prof_Testim","prof_Tweight","prof_S","prof_Sestim","prof_Sweight")
    for v in list_v
      tmp=MITprofAnalysis.csv_of_variables(v,csv=csv_file,path=pth)
      temp_file=joinpath(pth,"$(v).csv")
      MITprofAnalysis.CSV.write(temp_file,MITprofAnalysis.DataFrame(tmp,:auto))      
    end
    MITprofAnalysis.csv_of_levels(10)
    @test isfile(joinpath(pth,"k10.csv"))

    df=MITprofAnalysis.read_pos_level(10)

    tmp=MITprofAnalysis.prepare_interpolation(Γ,df.lon,df.lat)
    np=size(tmp[1],1)
    co=[(f=tmp[1][ii,:],i=tmp[2][ii,:],j=tmp[3][ii,:],w=tmp[4][ii,:]) for ii in 1:np]
    fil=joinpath(pth,"profile_coeffs.jld2")
    MITprofAnalysis.save_object(fil,co)

    MITprofAnalysis.add_coeffs!(df)
    df=MITprofAnalysis.CSV.read(joinpath(pth,"profile_positions.csv"),MITprofAnalysis.DataFrame)
    MITprofAnalysis.add_level!(df,10)
    @test "T" in names(df)
    
    #more 

    df=MITprofAnalysis.trim(df,:TS)
    df.pos=MITprofAnalysis.parse_pos.(df.pos)
    df.Td=df.T-df.Te
    df.Sd=df.S-df.Se
    df=MITprofAnalysis.trim_high_cost(df,:T,fcmax=5.0)  
    MITprofAnalysis.add_climatology_factors!(df)
    MITprofAnalysis.add_tile!(df,Γ,30)  
    d0=Dates.DateTime("2002-01-01T00:00:00")
    d1=Dates.DateTime("2002-02-01T00:00:00")
    df1=MITprofAnalysis.subset(df,dates=(d0,d1))
    df2=MITprofAnalysis.subset(df,lons=(-180,0),lats=(20,50),dates=(d0,d1))
    @test !isempty(df2)

    G=GriddedFields.load()
    P=( variable=:Td, level=10, year=2002, month=1, input_path=MITprof.default_path,
        statistic=:mean, npoint=9, nmon=3, rng=(-1.0,1.0))
    df1=MITprofAnalysis.trim( MITprofAnalysis.read_pos_level(P.level,path=P.input_path),:T )
    GriddedFields.update_tile!(G,P.npoint)
    ar1=G.array()
    sta1=MITprofStat.stat_monthly!(ar1,df1,P.variable,P.statistic,P.year,P.month,G,nmon=P.nmon)
    @test !isempty(sta1)

    ##

    file,list=MITprofStat.geostat_config(output_path=MITprof.default_path,years=2002:2002)

    for nmap in 1:size(list,1)
      MITprofStat.stat_driver(; varia=:Td, level=10,
      nmap=nmap, sta=:mean, output_path=MITprof.default_path, output_to_file=true)
    end

    G=GriddedFields.load()
    x=MITprofStat.stat_combine(G,10,:Td, 12,input_path=MITprof.default_path)
    @test !isempty(x)

    ##
    
    dates=[ArgoTools.DateTime(2011,1,10) ArgoTools.DateTime(2011,1,20)]
    (fac0,fac1,rec0,rec1)=GriddedFields.monthly_climatology_factors(dates)
    (fac0,fac1,rec0,rec1)=GriddedFields.monthly_climatology_factors(dates[1])
    @test isapprox(fac0,0.20967741935483875)
    @test rec0==12

    ##

    ArgoFiles.scan_txt("ar_index_global_prof.txt",do_write=true)
    @test isfile(joinpath(tempdir(),"ar_index_global_prof.csv"))

    ArgoFiles.scan_txt("argo_synthetic-profile_index.txt",do_write=true)
    @test isfile(joinpath(tempdir(),"argo_synthetic-profile_index.csv"))

    b=read(OneArgoFloat(),wmo=2900668)
    @test isa(b,OneArgoFloat)

    f1=CairoMakie.plot(b,option=:samples)
    f2=CairoMakie.plot(b,option=:TS)
    f3=CairoMakie.plot(b,option=:standard)
    @test isa(f3,CairoMakie.Figure)

end

@testset "ArgoParquet.jl" begin
    folder_pq=Argo_parquet.sample_download("ARGO_PHY_SAMPLE_QC")
    da=Argo_parquet.Dataset(folder_pq)
    df2=Argo_parquet.get_subset_region(da.Dataset)
    (lo,la,te)=Argo_parquet.get_lon_lat_temp(df2)
    (lo,la,te)=Argo_parquet.get_positions(df2)
    df3=Argo_parquet.get_subset_float(da.Dataset,ID=1901730)
    @test isa(df3,Argo_parquet.DataFrame)
end


