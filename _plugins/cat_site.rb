# frozen_string_literal: true
# 우아학과: 학과 × 지역 개설 대학 목록 페이지
require_relative 'cat_pages'

module WooaCatSite
  MIN_SCHOOLS = 5 # 개설 대학이 이보다 적은 학과는 페이지를 만들지 않는다

  # "법학과"·"법학부"·"법학전공" 을 하나로 묶는 키
  def self.key_of(name)
    name.gsub(/\([^)]*\)|\[[^\]]*\]/, '').gsub(/\s+/, '').sub(/(학과|학부|전공|과|부)\z/, '')
  end

  class Generator < Jekyll::Generator
    safe true
    priority :low

    def generate(site)
      schools = Dir.glob(File.join(site.source, '_rawdata/schools_*.json')).flat_map { |f| JSON.parse(File.read(f, encoding: 'utf-8')) }
      return if schools.empty?

      groups = {} # key => school slug => [school, majors]
      schools.each do |s|
        s['majors'].to_a.each do |m|
          key = WooaCatSite.key_of(m['name'].to_s)
          next if key.empty? || m['name'].to_s =~ /자율|자유|무전공|계열|학과간|연계|융합전공\z/

          entry = ((groups[key] ||= {})[s['slug']] ||= [s, []])
          entry[1] << m
        end
      end
      groups.select! { |_, v| v.size >= MIN_SCHOOLS }

      labels = {}
      slugs = {}
      items = []
      groups.sort_by { |k, v| [-v.size, k] }.each do |key, by_school|
        names = by_school.values.flat_map { |_, ms| ms.map { |m| m['name'].gsub(/\([^)]*\)|\[[^\]]*\]/, '').strip } }
        label = names.tally.max_by { |n, c| [n.end_with?('과') ? 1 : 0, c, -n.length] }.first
        slug = WooaHub.slugify(label)
        next if slug.empty? || slugs.value?(slug)

        labels[key] = label
        slugs[key] = slug
        by_school.each_value { |school, majors| items << item(school, majors, key) }
      end

      builder = WooaCat::Builder.new(site, items, conf(slugs, labels))
      n = builder.build
      link_pages(site, builder, slugs, labels, groups)
      Jekyll.logger.info 'CatGenerator:', "학과 #{slugs.size}개, 학과×지역 페이지 #{n}개"
    end

    private

    def item(school, majors, key)
      variants = majors.map { |m| m['name'] }.uniq
      terms = majors.map { |m| m['term'] }.reject { |t| t.to_s.empty? }.uniq
      capacity = majors.map { |m| m['capacity'].to_i }.sum
      info = [variants.first(3).join(', ')]
      info << terms.join('/') unless terms.empty?
      info << "정원 #{WooaHub.comma(capacity)}명" if capacity.positive?
      careers = majors.flat_map { |m| Array(m['careers']) }.uniq
      { name: school['schoolName'], url: "/school/#{school['slug']}/", cats: [key], sido: school['doShort'],
        city: school['sigungu'].to_s, dong: '', addr: '', phone: '', sub: "#{school['schoolType']} · #{school['sigungu']}",
        extra: info.join(' · '), careers: careers, terms: terms, type: school['schoolType'].to_s,
        affil: majors.first['affil'].to_s }
    end

    # 시도·시군구·학교 페이지에서 학과 페이지로 연결
    def link_pages(site, builder, slugs, labels, groups)
      by_school = Hash.new { |h, k| h[k] = [] }
      slugs.each_key { |key| groups[key].each_key { |slug| by_school[slug] << key } }
      site.pages.each do |page|
        case page.data['layout']
        when 'do' then page.data['catLinks'] = builder.links_for(page.data['doShort'])
        when 'sigungu' then page.data['catLinks'] = builder.links_for(page.data['doShort'], page.data['sigungu'])
        when 'school'
          keys = by_school[page.url.split('/').last]
          page.data['catLinks'] = keys.first(40).map do |k|
            { 'name' => labels[k], 'count' => groups[k].size, 'url' => builder.url_for(k) }
          end
        end
      end
    end

    def conf(slugs, labels)
      {
        slugs: slugs,
        labels: labels,
        title_tail: '개설 대학·정원',
        index_title: '학과별 개설 대학 찾기',
        index_lead: '학과를 고르면 그 학과가 있는 대학을 전국, 시도, 시군구별로 볼 수 있습니다.',
        source: '한국대학교육협의회 대학별 학과정보 공공데이터 기준입니다. 학과 개편으로 이름이 바뀌거나 모집이 중단될 수 있으니 모집요강에서 확인하세요.',
        stats: method(:stats),
        list_all: true,
        chip_cap: 30,
        cap: 60,
        faq: [
          ['모집 인원과 전형은 어디서 확인하나요?', '해당 대학의 올해 모집요강과 대학어디가(adiga.kr)에서 확인하세요.'],
          ['같은 학과라도 이름이 다른가요?', '대학에 따라 학과, 학부, 전공으로 이름이 다를 수 있어 비슷한 이름을 묶어 보여줍니다.']
        ]
      }
    end

    def stats(list, _key)
      lines = []
      types = WooaHub.tally(list.map { |i| i[:type] })
      lines << "학교 구분: #{types.first(4).map { |t, n| "#{t} #{WooaHub.comma(n)}곳" }.join(', ')}" unless types.empty?
      terms = WooaHub.tally(list.flat_map { |i| i[:terms] })
      lines << "수업연한: #{terms.first(3).map { |t, n| "#{t} #{WooaHub.comma(n)}곳" }.join(', ')}" unless terms.empty?
      affil = WooaHub.tally(list.map { |i| i[:affil] }).first
      lines << "계열: #{affil.first}" if affil
      careers = WooaHub.tally(list.flat_map { |i| i[:careers] }).first(8)
      lines << "졸업 후 진로로 많이 안내된 직업: #{careers.map(&:first).join(', ')}" unless careers.empty?
      %(<ul class="hub-facts">#{lines.map { |l| "<li>#{WooaHub.h(l)}</li>" }.join}</ul>)
    end
  end
end
