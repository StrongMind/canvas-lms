require File.expand_path(File.dirname(__FILE__) + '/../../../spec_helper.rb')

describe Canvas::Cdn::S3Uploader do
  let(:s3) { double("s3", bucket: double("bucket")) }

  def stub_cdn_config(options)
    allow(Canvas::Cdn).to receive(:config).and_return(
      ActiveSupport::OrderedOptions.new.merge(region: 'us-east-1', bucket: 'cdn').merge(options)
    )
  end

  it "passes explicit keys when both are configured" do
    stub_cdn_config(aws_access_key_id: 'id', aws_secret_access_key: 'secret')
    expect(Aws::S3::Resource).to receive(:new).
      with(region: 'us-east-1', access_key_id: 'id', secret_access_key: 'secret').and_return(s3)
    Canvas::Cdn::S3Uploader.new
  end

  it "passes no keys when they are not configured" do
    stub_cdn_config({})
    expect(Aws::S3::Resource).to receive(:new).with(region: 'us-east-1').and_return(s3)
    Canvas::Cdn::S3Uploader.new
  end

  it "passes no keys when they are blank" do
    stub_cdn_config(aws_access_key_id: '', aws_secret_access_key: '')
    expect(Aws::S3::Resource).to receive(:new).with(region: 'us-east-1').and_return(s3)
    Canvas::Cdn::S3Uploader.new
  end
end
